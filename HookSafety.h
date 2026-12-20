#ifndef WALF_HOOK_SAFETY_H
#define WALF_HOOK_SAFETY_H
#include <stdint.h>
#include <stdbool.h>
#include <string.h>
#include <stddef.h>

// Adapted from WAOSVersion's HookSafety.h (551UK), which in turn adapts
// MIT-licensed hooking helpers. See THIRD_PARTY_LICENSES.md.
//
// ARM64 immediate B instructions can be short branch veneers. Reject them
// conservatively instead of asking a hook engine to relocate a tiny thunk.
static inline bool WAARM64InstructionSupported(uint32_t insn) {
    return !((insn & 0xFC000000) == 0x14000000);
}

// Resolve only the verified B +4 veneer used by deprecation exports in
// recent WhatsApp builds. Keep arbitrary branches rejected, and never read
// outside __text. Both exported BOOL names may alias this entry, so callers
// must deduplicate targets.
static inline const void *WAResolveDeprecationEntry(const void *target,
                                                    const void *textStart, size_t textSize) {
    uintptr_t p = (uintptr_t)target, start = (uintptr_t)textStart;
    if (!target || !textStart || p % 4 || p < start || textSize < 4 || p - start > textSize - 4) return NULL;
    uint32_t first;
    memcpy(&first, target, 4);
    if (WAARM64InstructionSupported(first)) return target;
    if (first != 0x14000001 || textSize < 12 || p - start > textSize - 12) return NULL;
    uint32_t body[2];
    memcpy(body, (const unsigned char *)target + 4, sizeof(body));
    // stp x29,x30,[sp,#-16]!; mov x29,sp -- verified normal function prologue.
    if (body[0] != 0xA9BF7BFD || body[1] != 0x910003FD) return NULL;
    return (const unsigned char *)target + 4;
}

static inline bool WAHookTargetSupported(const void *target) {
    if (!target) return false;
#if defined(__aarch64__) || defined(__arm64__)
    if ((uintptr_t)target % sizeof(uint32_t)) return false;
    uint32_t insn;
    memcpy(&insn, target, sizeof(insn));
    return WAARM64InstructionSupported(insn);
#else
    return true;
#endif
}
#endif
