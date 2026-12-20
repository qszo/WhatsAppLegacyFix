// Adapted from WAOSVersion's Rebind.c (551UK), which adapts WAImmortal's
// rebinding implementation, MIT (c) 2026 TurkBro. See THIRD_PARTY_LICENSES.md.
#include "Rebind.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <stdatomic.h>
#include <string.h>
#include <mach/mach.h>
#include <mach/vm_map.h>
#include <mach/vm_page_size.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>

static char *appPrefix;
struct rebindings_entry {
    struct wa_rebinding *rebindings;
    size_t rebindings_nel;
    struct rebindings_entry *next;
};

static _Atomic(struct rebindings_entry *) _rebindings_head = NULL;

static int prepend_rebindings(_Atomic(struct rebindings_entry *) *rebindings_head,
                              struct wa_rebinding rebindings[],
                              size_t nel) {
    struct rebindings_entry *new_entry = (struct rebindings_entry *)malloc(sizeof(struct rebindings_entry));
    if (!new_entry) return -1;
    new_entry->rebindings = (struct wa_rebinding *)malloc(sizeof(struct wa_rebinding) * nel);
    if (!new_entry->rebindings) {
        free(new_entry);
        return -1;
    }
    memcpy(new_entry->rebindings, rebindings, sizeof(struct wa_rebinding) * nel);
    new_entry->rebindings_nel = nel;
    // Single installer, concurrent dyld readers. Publish only fully initialized entries.
    new_entry->next = atomic_load(rebindings_head);
    atomic_store(rebindings_head, new_entry);
    return 0;
}

static void perform_rebinding_with_section(struct rebindings_entry *rebindings,
                                           const struct section_64 *section,
                                           intptr_t slide,
                                           const struct nlist_64 *symtab,
                                           const char *strtab,
                                           const uint32_t *indirect_symtab, uint32_t nindirect,
                                           uint32_t nsyms, uint32_t strsize, const char *image, int mainImage) {
    if (section->reserved1 > nindirect || section->size / sizeof(void *) > nindirect - section->reserved1) return;
    uint32_t *indirect_symbol_indices = (uint32_t *)(indirect_symtab + section->reserved1);
    void **indirect_symbol_bindings = (void **)((uintptr_t)slide + section->addr);

    size_t count = section->size / sizeof(void *);
    for (size_t i = 0; i < count; i++) {
        uint32_t symtab_index = indirect_symbol_indices[i];
        if (symtab_index == INDIRECT_SYMBOL_ABS ||
            symtab_index == INDIRECT_SYMBOL_LOCAL ||
            symtab_index == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) {
            continue;
        }
        if (symtab_index >= nsyms) continue;
        uint32_t strtab_offset = symtab[symtab_index].n_un.n_strx;
        if (strtab_offset >= strsize || strsize - strtab_offset < 2) continue;
        const char *symbol_name = strtab + strtab_offset;
        if (symbol_name[0] != '_' || !symbol_name[1] || !memchr(symbol_name, 0, strsize - strtab_offset)) {
            continue;
        }

        struct rebindings_entry *cur = rebindings;
        while (cur) {
            for (size_t j = 0; j < cur->rebindings_nel; j++) {
                if (strcmp(&symbol_name[1], cur->rebindings[j].name) == 0) {
                    const char *scope = cur->rebindings[j].image;
                    if (scope) {
                        if (!*scope && !mainImage) continue;
                        size_t length = strlen(image), suffix = strlen(scope);
                        if (suffix && (length < suffix || strcmp(image + length - suffix, scope))) continue;
                    }
                    if (indirect_symbol_bindings[i] == cur->rebindings[j].replacement) goto symbol_loop;
                    vm_address_t page = trunc_page((vm_address_t)&indirect_symbol_bindings[i]);
                    vm_address_t region = page;
                    vm_size_t regionSize = 0;
                    vm_region_basic_info_data_64_t info;
                    mach_msg_type_number_t infoCount = VM_REGION_BASIC_INFO_COUNT_64;
                    mach_port_t object = MACH_PORT_NULL;
                    kern_return_t query = vm_region_64(mach_task_self(), &region, &regionSize, VM_REGION_BASIC_INFO_64,
                                                       (vm_region_info_t)&info, &infoCount, &object);
                    if (object != MACH_PORT_NULL) mach_port_deallocate(mach_task_self(), object);
                    if (query != KERN_SUCCESS || region > page) goto symbol_loop;
                    kern_return_t kr = vm_protect(mach_task_self(), page, vm_page_size, FALSE,
                                                  VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
                    if (kr == KERN_SUCCESS) {
                        indirect_symbol_bindings[i] = cur->rebindings[j].replacement;
                        vm_protect(mach_task_self(), page, vm_page_size, FALSE, info.protection);
                    }
                    goto symbol_loop;
                }
            }
            cur = cur->next;
        }
    symbol_loop:;
    }
}

static void rebind_symbols_for_image(struct rebindings_entry *rebindings,
                                     const struct mach_header *header,
                                     intptr_t slide) {
    if (!header || header->magic != MH_MAGIC_64) return;
    Dl_info selfInfo;
    if (dladdr((const void *)&_rebindings_head, &selfInfo) != 0 &&
        header == (const struct mach_header *)selfInfo.dli_fbase) {
        return;
    }
    Dl_info info;
    if (dladdr(header, &info) == 0 || !info.dli_fname || !appPrefix ||
        strncmp(info.dli_fname, appPrefix, strlen(appPrefix)) != 0) {
        return;
    }

    const struct segment_command_64 *cur_seg_cmd;
    const struct segment_command_64 *linkedit_segment = NULL;
    const struct symtab_command *symtab_cmd = NULL;
    const struct dysymtab_command *dysymtab_cmd = NULL;

    uintptr_t cur = (uintptr_t)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++, cur += cur_seg_cmd->cmdsize) {
        cur_seg_cmd = (const struct segment_command_64 *)cur;
        if (cur_seg_cmd->cmd == LC_SEGMENT_64) {
            if (strcmp(cur_seg_cmd->segname, SEG_LINKEDIT) == 0) {
                linkedit_segment = cur_seg_cmd;
            }
        } else if (cur_seg_cmd->cmd == LC_SYMTAB) {
            symtab_cmd = (const struct symtab_command *)cur_seg_cmd;
        } else if (cur_seg_cmd->cmd == LC_DYSYMTAB) {
            dysymtab_cmd = (const struct dysymtab_command *)cur_seg_cmd;
        }
    }

    if (!symtab_cmd || !dysymtab_cmd || !linkedit_segment || !dysymtab_cmd->nindirectsyms) {
        return;
    }

    uintptr_t linkedit_base = (uintptr_t)slide + linkedit_segment->vmaddr - linkedit_segment->fileoff;
    const struct nlist_64 *symtab = (const struct nlist_64 *)(linkedit_base + symtab_cmd->symoff);
    const char *strtab = (const char *)(linkedit_base + symtab_cmd->stroff);
    const uint32_t *indirect_symtab = (const uint32_t *)(linkedit_base + dysymtab_cmd->indirectsymoff);

    cur = (uintptr_t)header + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < header->ncmds; i++, cur += cur_seg_cmd->cmdsize) {
        cur_seg_cmd = (const struct segment_command_64 *)cur;
        if (cur_seg_cmd->cmd == LC_SEGMENT_64) {
            if (strcmp(cur_seg_cmd->segname, SEG_DATA) != 0 &&
                strcmp(cur_seg_cmd->segname, "__DATA_CONST") != 0) {
                continue;
            }
            for (uint32_t j = 0; j < cur_seg_cmd->nsects; j++) {
                const struct section_64 *sect =
                    (const struct section_64 *)(cur + sizeof(struct segment_command_64)) + j;
                uint32_t type = sect->flags & SECTION_TYPE;
                if (type == S_LAZY_SYMBOL_POINTERS || type == S_NON_LAZY_SYMBOL_POINTERS) {
                    perform_rebinding_with_section(rebindings, sect, slide, symtab, strtab, indirect_symtab,
                                                   dysymtab_cmd->nindirectsyms, symtab_cmd->nsyms,
                                                   symtab_cmd->strsize, info.dli_fname,
                                                   header == _dyld_get_image_header(0));
                }
            }
        }
    }
}

static void _rebind_symbols_for_image(const struct mach_header *header, intptr_t slide) {
    rebind_symbols_for_image(atomic_load(&_rebindings_head), header, slide);
}

int wa_rebind_symbols(struct wa_rebinding rebindings[], size_t rebindings_nel) {
    if (!appPrefix) {
        const char *executable = _dyld_get_image_name(0);
        const char *slash = executable ? strrchr(executable, '/') : NULL;
        if (!slash) return -1;
        size_t length = (size_t)(slash - executable) + 1;
        appPrefix = calloc(length + 1, 1);
        if (!appPrefix) return -1;
        memcpy(appPrefix, executable, length);
    }
    int retval = prepend_rebindings(&_rebindings_head, rebindings, rebindings_nel);
    if (retval < 0) return retval;

    if (!atomic_load(&_rebindings_head)->next) {
        _dyld_register_func_for_add_image(_rebind_symbols_for_image);
    } else {
        uint32_t c = _dyld_image_count();
        for (uint32_t i = 0; i < c; i++) {
            _rebind_symbols_for_image(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i));
        }
    }
    return retval;
}
