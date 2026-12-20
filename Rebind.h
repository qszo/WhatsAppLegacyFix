#pragma once
#include <stddef.h>

struct wa_rebinding {
    const char *name;
    void *replacement;
    // NULL selects all app images, "" the executable, otherwise a path suffix.
    const char *image;
};

int wa_rebind_symbols(struct wa_rebinding rebindings[], size_t count);
