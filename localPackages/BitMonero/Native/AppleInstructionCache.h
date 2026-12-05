#ifndef BITMONERO_APPLE_INSTRUCTION_CACHE_H
#define BITMONERO_APPLE_INSTRUCTION_CACHE_H

#ifndef __ASSEMBLER__
#include <libkern/OSCacheControl.h>

static inline void bitmonero_clear_instruction_cache(char *begin, char *end) {
    sys_icache_invalidate(begin, (size_t)(end - begin));
}

#define __builtin___clear_cache(begin, end) bitmonero_clear_instruction_cache(begin, end)
#endif

#endif
