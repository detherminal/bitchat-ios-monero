#ifndef BITMONERO_NATIVE_H
#define BITMONERO_NATIVE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum {
    BITMONERO_MAINNET = 0,
    BITMONERO_TESTNET = 1,
    BITMONERO_STAGENET = 2,
};

const char *bitmonero_version(void);
bool bitmonero_address_is_valid(const char *address, uint8_t network);

#ifdef __cplusplus
}
#endif

#endif
