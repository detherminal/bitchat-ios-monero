#include "BitMoneroNative.h"

#include "version.h"
#include "wallet/api/wallet2_api.h"

#include <cstring>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <memory>
#include <thread>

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

class WalletSyncProgressListener final : public Monero::WalletListener {
public:
    WalletSyncProgressListener(bitmonero_wallet_sync_progress_callback callback, void *context,
                               bitmonero_wallet_sync_checkpoint_callback checkpoint_callback,
                               void *checkpoint_context)
        : callback_(callback), context_(context), checkpoint_callback_(checkpoint_callback),
          checkpoint_context_(checkpoint_context), last_checkpoint_(std::chrono::steady_clock::now()) {}

    void moneySpent(const std::string &, uint64_t) override {}
    void moneyReceived(const std::string &, uint64_t) override {}
    void unconfirmedMoneyReceived(const std::string &, uint64_t) override {}
    void newBlock(uint64_t height) override {
        report(height, daemon_height_);
        if (wallet_ != nullptr && checkpoint_callback_ != nullptr &&
            std::chrono::steady_clock::now() - last_checkpoint_ >= std::chrono::seconds(30)) {
            checkpoint_requested_.store(true, std::memory_order_relaxed);
            wallet_->stop();
        }
    }
    void updated() override {}
    void refreshed() override {}

    void reportCurrent(const Monero::Wallet &wallet) {
        updateDaemonHeight(wallet);
        report(wallet.blockChainHeight(), daemon_height_);
    }

    void reportScanStart(uint64_t height, const Monero::Wallet &wallet) {
        updateDaemonHeight(wallet);
        report(height, daemon_height_);
    }

    void attachWallet(Monero::Wallet &wallet) { wallet_ = &wallet; }

    bool takeCheckpointRequest() {
        const bool requested = checkpoint_requested_.exchange(false, std::memory_order_relaxed);
        if (requested) last_checkpoint_ = std::chrono::steady_clock::now();
        return requested;
    }

    void reportCheckpoint(const Monero::Wallet &wallet) const {
        if (checkpoint_callback_ != nullptr) {
            checkpoint_callback_(wallet.blockChainHeight(), checkpoint_context_);
        }
    }

    void report(uint64_t wallet_height, uint64_t daemon_height) const {
        if (callback_ != nullptr) {
            callback_(wallet_height, daemon_height, context_);
        }
    }

private:
    void updateDaemonHeight(const Monero::Wallet &wallet) {
        daemon_height_ = wallet.daemonBlockChainHeight();
        if (daemon_height_ == 0) {
            daemon_height_ = wallet.estimateBlockChainHeight();
        }
    }

    bitmonero_wallet_sync_progress_callback callback_;
    void *context_;
    bitmonero_wallet_sync_checkpoint_callback checkpoint_callback_;
    void *checkpoint_context_;
    Monero::Wallet *wallet_ = nullptr;
    std::atomic<bool> checkpoint_requested_{false};
    std::chrono::steady_clock::time_point last_checkpoint_;
    uint64_t daemon_height_ = 0;
};

bool continue_with_checkpoints(Monero::Wallet &wallet, WalletSyncProgressListener &listener) {
    while (listener.takeCheckpointRequest()) {
        auto *history = wallet.history();
        if (history == nullptr) return false;
        history->refresh();
        if (!wallet.store("")) return false;
        listener.reportCheckpoint(wallet);
        if (wallet.synchronized()) break;
        if (!wallet.refresh()) return false;
    }
    return true;
}

bool refresh_with_checkpoints(Monero::Wallet &wallet, WalletSyncProgressListener &listener) {
    return wallet.refresh() && continue_with_checkpoints(wallet, listener);
}

bool rescan_with_checkpoints(Monero::Wallet &wallet, WalletSyncProgressListener &listener) {
    return wallet.rescanBlockchain() && continue_with_checkpoints(wallet, listener);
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
    return read_wallet([&] {
        auto *wallet = wallet_manager().recoveryWallet(
            path, password, seed, static_cast<Monero::NetworkType>(network), restore_height);
        if (wallet != nullptr) {
            int status = Monero::Wallet::Status_Ok;
            std::string error;
            wallet->statusWithErrorString(status, error);
            if (status != Monero::Wallet::Status_Ok) {
                return static_cast<Monero::Wallet *>(nullptr);
            }
            // Android reapplies the birthday after recovery because recovery
            // can reset wallet2's in-memory refresh start while importing keys.
            wallet->setRefreshFromBlockHeight(restore_height);
            wallet->statusWithErrorString(status, error);
            if (status != Monero::Wallet::Status_Ok) {
                return static_cast<Monero::Wallet *>(nullptr);
            }
        }
        return wallet;
    }, [&](Monero::Wallet &wallet) {
        info->restore_height = wallet.getRefreshFromBlockHeight();
        const bool address_copied = copy_string(wallet.mainAddress(), info->address, sizeof(info->address));
        // Persist the recovered keys and refresh height before closing this
        // temporary Wallet instance; the next sync opens a fresh instance.
        return address_copied && wallet.store("");
    });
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
                           size_t transaction_capacity, size_t *transaction_count,
                           bitmonero_wallet_sync_progress_callback progress_callback,
                           void *progress_context,
                           bitmonero_wallet_sync_checkpoint_callback checkpoint_callback,
                           void *checkpoint_context) {
    if (!valid_wallet_arguments(path, password, network) || daemon_address == nullptr ||
        *daemon_address == '\0' || proxy_address == nullptr || snapshot == nullptr ||
        transactions == nullptr || transaction_count == nullptr) {
        return false;
    }
    WalletSyncProgressListener listener(progress_callback, progress_context,
                                       checkpoint_callback, checkpoint_context);
    return read_wallet([&] {
        return wallet_manager().openWallet(path, password, static_cast<Monero::NetworkType>(network), 1, &listener);
    }, [&](Monero::Wallet &wallet) {
        listener.attachWallet(wallet);
        const std::string daemon(daemon_address);
        const bool tls = daemon.rfind("https://", 0) == 0;
        if (!wallet.init(daemon, 0, "", "", tls, false, proxy_address)) {
            return false;
        }
        listener.reportCurrent(wallet);
        if (!refresh_with_checkpoints(wallet, listener)) {
            return false;
        }
        // wallet2 can expose a transient zero balance until the transaction
        // history has rebuilt its transfer cache after refresh. Android forces
        // this rebuild before reading balance; keep the same ordering here.
        auto *history = wallet.history();
        if (history == nullptr) {
            return false;
        }
        history->refresh();
        // Persist the rebuilt transfer cache before reading balance. Android
        // uses this ordering for restored wallets because wallet2 may still
        // report zero immediately after refresh/history materialization.
        wallet.store("");
        uint64_t balance = 0;
        uint64_t unlocked_balance = 0;
        for (int attempt = 0; attempt < 4; ++attempt) {
            const uint64_t current_balance = wallet.balance(0);
            const uint64_t current_unlocked_balance = wallet.unlockedBalance(0);
            if (current_balance > balance ||
                (current_balance == balance && current_unlocked_balance > unlocked_balance)) {
                balance = current_balance;
                unlocked_balance = current_unlocked_balance;
            }
            if (current_balance > 0 || (balance > 0 && attempt > 0) || attempt == 3) {
                break;
            }
            std::this_thread::sleep_for(std::chrono::seconds(1));
        }
        snapshot->balance = balance;
        snapshot->unlocked_balance = unlocked_balance;
        snapshot->wallet_height = wallet.blockChainHeight();
        snapshot->daemon_height = wallet.daemonBlockChainHeight();
        snapshot->synchronized = wallet.synchronized();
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

bool bitmonero_wallet_rescan(const char *path, const char *password, uint8_t network,
                            const char *daemon_address, const char *proxy_address,
                            uint64_t restore_height,
                            bitmonero_wallet_sync_progress_callback progress_callback,
                            void *progress_context,
                            bitmonero_wallet_sync_checkpoint_callback checkpoint_callback,
                            void *checkpoint_context) {
    if (!valid_wallet_arguments(path, password, network) || daemon_address == nullptr ||
        *daemon_address == '\0' || proxy_address == nullptr ||
        std::strncmp(daemon_address, "https://", 8) != 0) {
        return false;
    }
    WalletSyncProgressListener listener(progress_callback, progress_context,
                                       checkpoint_callback, checkpoint_context);
    return read_wallet([&] {
        return wallet_manager().openWallet(path, password, static_cast<Monero::NetworkType>(network), 1, &listener);
    }, [&](Monero::Wallet &wallet) {
        listener.attachWallet(wallet);
        const std::string daemon(daemon_address);
        if (!wallet.init(daemon, 0, "", "", true, false, proxy_address)) {
            return false;
        }
        listener.reportScanStart(restore_height, wallet);
        wallet.setRefreshFromBlockHeight(restore_height);
        if (!rescan_with_checkpoints(wallet, listener)) {
            return false;
        }
        return wallet.store("");
    });
}

namespace {

bool prepare_transfer(Monero::Wallet &wallet, const char *daemon_address, const char *proxy_address,
                     const char *destination, uint64_t amount,
                     Monero::PendingTransaction *&pending) {
    if (daemon_address == nullptr || std::strncmp(daemon_address, "https://", 8) != 0 ||
        proxy_address == nullptr || destination == nullptr || *destination == '\0' || amount == 0) {
        return false;
    }
    if (!Monero::Wallet::addressValid(destination, wallet.nettype())) {
        return false;
    }
    const std::string daemon(daemon_address);
    const bool tls = daemon.rfind("https://", 0) == 0;
    if (!wallet.init(daemon, 0, "", "", tls, false, proxy_address) || !wallet.refresh()) {
        return false;
    }
    pending = wallet.createTransaction(
        destination, "", Monero::optional<uint64_t>(amount), 0,
        Monero::PendingTransaction::Priority_Medium
    );
    return pending != nullptr && pending->status() == Monero::PendingTransaction::Status_Ok;
}

Monero::Wallet *open_wallet(const char *path, const char *password, uint8_t network) {
    return wallet_manager().openWallet(path, password, static_cast<Monero::NetworkType>(network));
}

}

bool bitmonero_wallet_estimate_transfer(const char *path, const char *password, uint8_t network,
                                        const char *daemon_address, const char *proxy_address,
                                        const char *destination, uint64_t amount,
                                        bitmonero_transfer_quote *quote) {
    if (!valid_wallet_arguments(path, password, network) || quote == nullptr || amount == 0 ||
        daemon_address == nullptr || proxy_address == nullptr || destination == nullptr ||
        !Monero::Wallet::addressValid(destination, static_cast<Monero::NetworkType>(network))) {
        return false;
    }
    return read_wallet([&] { return open_wallet(path, password, network); }, [&](Monero::Wallet &wallet) {
        Monero::PendingTransaction *pending = nullptr;
        const bool prepared = prepare_transfer(wallet, daemon_address, proxy_address, destination, amount, pending);
        if (pending == nullptr) {
            return false;
        }
        if (prepared) {
            quote->amount = amount;
            quote->fee = pending->fee();
        }
        wallet.disposeTransaction(pending);
        return prepared;
    });
}

bool bitmonero_wallet_create_signed_transaction(const char *path, const char *password, uint8_t network,
                                                const char *daemon_address, const char *proxy_address,
                                                const char *destination, uint64_t amount, uint64_t maximum_fee,
                                                const char *transaction_file, uint64_t *actual_fee,
                                                char *transaction_id, size_t transaction_id_capacity) {
    if (!valid_wallet_arguments(path, password, network) || amount == 0 || actual_fee == nullptr ||
        transaction_file == nullptr || *transaction_file == '\0' || transaction_id == nullptr ||
        transaction_id_capacity < 65 || daemon_address == nullptr || proxy_address == nullptr ||
        destination == nullptr || !Monero::Wallet::addressValid(destination, static_cast<Monero::NetworkType>(network))) {
        return false;
    }
    std::memset(transaction_id, 0, transaction_id_capacity);
    *actual_fee = 0;
    return read_wallet([&] { return open_wallet(path, password, network); }, [&](Monero::Wallet &wallet) {
        Monero::PendingTransaction *pending = nullptr;
        if (!prepare_transfer(wallet, daemon_address, proxy_address, destination, amount, pending)) {
            if (pending != nullptr) {
                wallet.disposeTransaction(pending);
            }
            return false;
        }

        const auto ids = pending->txid();
        const uint64_t fee = pending->fee();
        const bool single_valid_id = ids.size() == 1 && ids.front().size() == 64;
        if (fee > maximum_fee || !single_valid_id) {
            wallet.disposeTransaction(pending);
            return false;
        }

        const bool committed = pending->commit(transaction_file, false);
        wallet.disposeTransaction(pending);
        if (!committed) {
            return false;
        }

        *actual_fee = fee;
        std::memcpy(transaction_id, ids.front().c_str(), ids.front().size());
        return true;
    });
}

bool bitmonero_wallet_send(const char *path, const char *password, uint8_t network,
                           const char *daemon_address, const char *proxy_address,
                           const char *destination, uint64_t amount, uint64_t maximum_fee,
                           uint64_t *actual_fee, char *transaction_ids,
                           size_t transaction_ids_capacity, size_t *transaction_count,
                           bool *wallet_stored) {
    if (!valid_wallet_arguments(path, password, network) || amount == 0 || actual_fee == nullptr ||
        transaction_ids == nullptr || transaction_ids_capacity < 65 || transaction_count == nullptr ||
        wallet_stored == nullptr || daemon_address == nullptr || proxy_address == nullptr ||
        destination == nullptr || !Monero::Wallet::addressValid(destination, static_cast<Monero::NetworkType>(network))) {
        return false;
    }
    std::memset(transaction_ids, 0, transaction_ids_capacity);
    *transaction_count = 0;
    *wallet_stored = false;
    return read_wallet([&] { return open_wallet(path, password, network); }, [&](Monero::Wallet &wallet) {
        Monero::PendingTransaction *pending = nullptr;
        if (!prepare_transfer(wallet, daemon_address, proxy_address, destination, amount, pending)) {
            if (pending != nullptr) {
                wallet.disposeTransaction(pending);
            }
            return false;
        }

        const auto ids = pending->txid();
        const uint64_t fee = pending->fee();
        const size_t slot_capacity = 65;
        const bool ids_fit = !ids.empty() && ids.size() <= transaction_ids_capacity / slot_capacity &&
            std::all_of(ids.begin(), ids.end(), [](const std::string &id) { return id.size() == 64; });
        if (fee > maximum_fee || !ids_fit) {
            wallet.disposeTransaction(pending);
            return false;
        }

        const bool committed = pending->commit();
        wallet.disposeTransaction(pending);
        if (!committed) {
            return false;
        }
        *actual_fee = fee;
        for (size_t index = 0; index < ids.size(); ++index) {
            std::memcpy(transaction_ids + (index * slot_capacity), ids[index].c_str(), slot_capacity);
        }
        *transaction_count = ids.size();
        *wallet_stored = wallet.store("");
        return true;
    });
}

bool bitmonero_wallet_submit_signed_transaction(const char *path, const char *password, uint8_t network,
                                                const char *daemon_address, const char *proxy_address,
                                                const char *signed_transaction_file) {
    if (!valid_wallet_arguments(path, password, network) || daemon_address == nullptr ||
        std::strncmp(daemon_address, "https://", 8) != 0 || proxy_address == nullptr ||
        signed_transaction_file == nullptr || *signed_transaction_file == '\0') {
        return false;
    }
    return read_wallet([&] { return open_wallet(path, password, network); }, [&](Monero::Wallet &wallet) {
        const std::string daemon(daemon_address);
        if (!wallet.init(daemon, 0, "", "", true, false, proxy_address)) {
            return false;
        }
        if (!wallet.submitTransaction(signed_transaction_file)) {
            return false;
        }
        wallet.store("");
        return true;
    });
}
