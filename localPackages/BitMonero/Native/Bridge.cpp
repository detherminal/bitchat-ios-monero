#include "BitMoneroNative.h"

#include "version.h"
#include "wallet/api/wallet2_api.h"

static_assert(BITMONERO_MAINNET == static_cast<int>(Monero::MAINNET));
static_assert(BITMONERO_TESTNET == static_cast<int>(Monero::TESTNET));
static_assert(BITMONERO_STAGENET == static_cast<int>(Monero::STAGENET));

const char *bitmonero_version(void) {
    return MONERO_VERSION;
}

bool bitmonero_address_is_valid(const char *address, uint8_t network) {
    if (address == nullptr || network > BITMONERO_STAGENET) {
        return false;
    }
    try {
        return Monero::Wallet::addressValid(address, static_cast<Monero::NetworkType>(network));
    } catch (...) {
        return false;
    }
}
