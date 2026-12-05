#ifndef BITMONERO_NATIVE_H
#define BITMONERO_NATIVE_H

#include <stdbool.h>
#include <stddef.h>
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

typedef struct {
    char address[107];
    uint64_t restore_height;
} bitmonero_wallet_info;

bool bitmonero_wallet_create(const char *path, const char *password, uint8_t network, bitmonero_wallet_info *info);
bool bitmonero_wallet_open(const char *path, const char *password, uint8_t network, bitmonero_wallet_info *info);
bool bitmonero_wallet_restore(const char *path, const char *password, uint8_t network,
                             const char *seed, uint64_t restore_height, bitmonero_wallet_info *info);
bool bitmonero_wallet_seed(const char *path, const char *password, uint8_t network, char *seed, size_t capacity);

#ifdef __cplusplus
}
#endif

#endif
