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

typedef struct {
    uint64_t balance;
    uint64_t unlocked_balance;
    uint64_t wallet_height;
    uint64_t daemon_height;
    bool synchronized;
    bool transactions_truncated;
} bitmonero_wallet_snapshot;

typedef struct {
    char transaction_id[65];
    uint64_t amount;
    uint64_t fee;
    uint64_t block_height;
    uint64_t confirmations;
    int64_t timestamp;
    uint8_t direction;
    bool pending;
    bool failed;
} bitmonero_wallet_transaction;

typedef struct {
    uint64_t amount;
    uint64_t fee;
} bitmonero_transfer_quote;

typedef void (*bitmonero_wallet_sync_progress_callback)(uint64_t wallet_height,
                                                       uint64_t daemon_height,
                                                       void *context);
typedef void (*bitmonero_wallet_sync_checkpoint_callback)(uint64_t wallet_height,
                                                         void *context);

bool bitmonero_wallet_create(const char *path, const char *password, uint8_t network, bitmonero_wallet_info *info);
bool bitmonero_wallet_open(const char *path, const char *password, uint8_t network, bitmonero_wallet_info *info);
bool bitmonero_wallet_restore(const char *path, const char *password, uint8_t network,
                             const char *seed, uint64_t restore_height, bitmonero_wallet_info *info);
bool bitmonero_wallet_seed(const char *path, const char *password, uint8_t network, char *seed, size_t capacity);
bool bitmonero_wallet_sync(const char *path, const char *password, uint8_t network,
                           const char *daemon_address, const char *proxy_address,
                           bitmonero_wallet_snapshot *snapshot,
                           bitmonero_wallet_transaction *transactions,
                           size_t transaction_capacity, size_t *transaction_count,
                           bitmonero_wallet_sync_progress_callback progress_callback,
                           void *progress_context,
                           bitmonero_wallet_sync_checkpoint_callback checkpoint_callback,
                           void *checkpoint_context);
bool bitmonero_wallet_rescan(const char *path, const char *password, uint8_t network,
                             const char *daemon_address, const char *proxy_address,
                             uint64_t restore_height,
                             bitmonero_wallet_sync_progress_callback progress_callback,
                             void *progress_context,
                             bitmonero_wallet_sync_checkpoint_callback checkpoint_callback,
                             void *checkpoint_context);
bool bitmonero_wallet_estimate_transfer(const char *path, const char *password, uint8_t network,
                                        const char *daemon_address, const char *proxy_address,
                                        const char *destination, uint64_t amount,
                                        bitmonero_transfer_quote *quote);
// Signs one transaction to a protected caller-selected file without broadcasting it.
bool bitmonero_wallet_create_signed_transaction(const char *path, const char *password, uint8_t network,
                                                const char *daemon_address, const char *proxy_address,
                                                const char *destination, uint64_t amount, uint64_t maximum_fee,
                                                const char *transaction_file, uint64_t *actual_fee,
                                                char *transaction_id, size_t transaction_id_capacity);
bool bitmonero_wallet_send(const char *path, const char *password, uint8_t network,
                           const char *daemon_address, const char *proxy_address,
                           const char *destination, uint64_t amount, uint64_t maximum_fee,
                           uint64_t *actual_fee, char *transaction_ids,
                           size_t transaction_ids_capacity, size_t *transaction_count,
                           bool *wallet_stored);
bool bitmonero_wallet_submit_signed_transaction(const char *path, const char *password, uint8_t network,
                                                const char *daemon_address, const char *proxy_address,
                                                const char *signed_transaction_file);

#ifdef __cplusplus
}
#endif

#endif
