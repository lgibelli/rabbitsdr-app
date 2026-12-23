// What the C library of Windows lacks and other people's code here calls. Every C file of the receivers' target begins with it.
#pragma once
#include <string.h>

/// Copies `from` and returns where it ended, so that the next one can go there.
static inline char *stpcpy(char *to, const char *from) {
    size_t n = strlen(from);
    memcpy(to, from, n + 1);
    return to + n;
}
