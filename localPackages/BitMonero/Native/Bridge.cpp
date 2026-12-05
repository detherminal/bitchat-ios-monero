#include "BitMoneroNative.h"

#include "version.h"
#include "wallet/api/wallet2_api.h"

#include <cstring>
#include <algorithm>
#include <memory>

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

namespace {

Monero::WalletManager &wallet_manager() {
    static auto *manager = Monero::WalletManagerFactory::getWalletManager();
    return *manager;
}

bool valid_wallet_arguments(const char *path, const char *password, uint8_t network) {
    return path != nullptr && *path != '\0' && password != nullptr &&
           *password != '\0' && network <= BITMONERO_STAGENET;
}

bool copy_string(const std::string &value, char *destination, size_t capacity) {
    if (value.empty() || value.size() >= capacity) {
        return false;
    }
    std::memcpy(destination, value.c_str(), value.size() + 1);
    return true;
}

template<typename OpenWallet, typename ReadWallet>
bool read_wallet(OpenWallet open_wallet, ReadWallet read) {
    try {
        // The WalletImpl destructor stops its refresh worker and closes without storing.
        const std::unique_ptr<Monero::Wallet> wallet(open_wallet());
        if (!wallet) {
            return false;
        }
        int status;
        std::string error;
        wallet->statusWithErrorString(status, error);
        return status == Monero::Wallet::Status_Ok && read(*wallet);
    } catch (...) {
        return false;
    }
}

template<typename OpenWallet>
bool read_wallet_info(OpenWallet open_wallet, bitmonero_wallet_info &info) {
    return read_wallet(open_wallet, [&](Monero::Wallet &wallet) {
        info.restore_height = wallet.getRefreshFromBlockHeight();
        return copy_string(wallet.mainAddress(), info.address, sizeof(info.address));
    });
}

}

bool bitmonero_wallet_create(const char *path, const char *password, uint8_t network, bitmonero_wallet_info *info) {
    if (!valid_wallet_arguments(path, password, network) || info == nullptr) {
        return false;
    }
    return read_wallet_info([&] {
        return wallet_manager().createWallet(path, password, "English", static_cast<Monero::NetworkType>(network));
    }, *info);
}

bool bitmonero_wallet_open(const char *path, const char *password, uint8_t network, bitmonero_wallet_info *info) {
    if (!valid_wallet_arguments(path, password, network) || info == nullptr) {
        return false;
    }
    return read_wallet_info([&] {
        return wallet_manager().openWallet(path, password, static_cast<Monero::NetworkType>(network));
    }, *info);
}

bool bitmonero_wallet_restore(const char *path, const char *password, uint8_t network,
                             const char *seed, uint64_t restore_height, bitmonero_wallet_info *info) {
    if (!valid_wallet_arguments(path, password, network) || seed == nullptr || *seed == '\0' || info == nullptr) {
        return false;
    }
    return read_wallet_info([&] {
        return wallet_manager().recoveryWallet(
            path, password, seed, static_cast<Monero::NetworkType>(network), restore_height);
    }, *info);
}

bool bitmonero_wallet_seed(const char *path, const char *password, uint8_t network, char *seed, size_t capacity) {
    if (!valid_wallet_arguments(path, password, network) || seed == nullptr || capacity == 0) {
        return false;
    }
    return read_wallet([&] {
        return wallet_manager().openWallet(path, password, static_cast<Monero::NetworkType>(network));
    }, [&](Monero::Wallet &wallet) {
        auto phrase = wallet.seed();
        const bool copied = copy_string(phrase, seed, capacity);
        memset_s(phrase.data(), phrase.size(), 0, phrase.size());
        return copied;
    });
}

bool bitmonero_wallet_sync(const char *path, const char *password, uint8_t network,
                           const char *daemon_address, const char *proxy_address,
                           bitmonero_wallet_snapshot *snapshot,
                           bitmonero_wallet_transaction *transactions,
                           size_t transaction_capacity, size_t *transaction_count) {
    if (!valid_wallet_arguments(path, password, network) || daemon_address == nullptr ||
        *daemon_address == '\0' || proxy_address == nullptr || snapshot == nullptr ||
        transactions == nullptr || transaction_count == nullptr) {
        return false;
    }
    return read_wallet([&] {
        return wallet_manager().openWallet(path, password, static_cast<Monero::NetworkType>(network));
    }, [&](Monero::Wallet &wallet) {
        const std::string daemon(daemon_address);
        const bool tls = daemon.rfind("https://", 0) == 0;
        if (!wallet.init(daemon, 0, "", "", tls, false, proxy_address)) {
            return false;
        }
        if (!wallet.refresh()) {
            return false;
        }
        snapshot->balance = wallet.balance();
        snapshot->unlocked_balance = wallet.unlockedBalance();
        snapshot->wallet_height = wallet.blockChainHeight();
        snapshot->daemon_height = wallet.daemonBlockChainHeight();
        snapshot->synchronized = wallet.synchronized();
        auto *history = wallet.history();
        if (history == nullptr) {
            return false;
        }
        history->refresh();
        const size_t history_count = static_cast<size_t>(history->count());
        const size_t copied_count = std::min(history_count, transaction_capacity);
        snapshot->transactions_truncated = copied_count < history_count;
        for (size_t index = 0; index < copied_count; ++index) {
            const auto *transaction = history->transaction(static_cast<int>(index));
            if (transaction == nullptr || !copy_string(transaction->hash(), transactions[index].transaction_id,
                                                         sizeof(transactions[index].transaction_id))) {
                return false;
            }
            transactions[index].amount = transaction->amount();
            transactions[index].fee = transaction->fee();
            transactions[index].block_height = transaction->blockHeight();
            transactions[index].confirmations = transaction->confirmations();
            transactions[index].timestamp = static_cast<int64_t>(transaction->timestamp());
            transactions[index].direction = static_cast<uint8_t>(transaction->direction());
            transactions[index].pending = transaction->isPending();
            transactions[index].failed = transaction->isFailed();
        }
        *transaction_count = copied_count;
        return wallet.store("");
    });
}
