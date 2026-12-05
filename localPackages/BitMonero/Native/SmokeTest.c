#include "BitMoneroNative.h"

#include <stdio.h>
#include <string.h>

int main(void) {
    // Monero v0.18.5.4 tests/unit_tests/uri.cpp uses this testnet address.
    const char *address = "9tTLtauaEKSj7xoVXytVH32R1pLZBk4VV4mZFGEh4wkXhDWqw1soPyf3fGixf1kni31VznEZkWNEza9d5TvjWwq5PaohYHC";
    if (strcmp(bitmonero_version(), "0.18.5.4") != 0 ||
        !bitmonero_address_is_valid(address, BITMONERO_TESTNET) ||
        bitmonero_address_is_valid(address, BITMONERO_MAINNET) ||
        bitmonero_address_is_valid(address, UINT8_MAX) ||
        bitmonero_address_is_valid("invalid", BITMONERO_TESTNET) ||
        bitmonero_address_is_valid(NULL, BITMONERO_TESTNET)) {
        fputs("Monero wallet bridge smoke test failed\n", stderr);
        return 1;
    }
    return 0;
}
