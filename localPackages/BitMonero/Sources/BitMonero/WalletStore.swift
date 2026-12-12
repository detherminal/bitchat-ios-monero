import Foundation
import os
import Security

#if canImport(BitMoneroNative)
import BitMoneroNative
#endif

#if canImport(BitMoneroNative)
private final class WalletSyncProgressContext: @unchecked Sendable {
    let report: @Sendable (BitMonero.WalletSyncProgress) -> Void
    let checkpoint: @Sendable (UInt64) -> Void

    init(
        report: @escaping @Sendable (BitMonero.WalletSyncProgress) -> Void,
        checkpoint: @escaping @Sendable (UInt64) -> Void
    ) {
        self.report = report
        self.checkpoint = checkpoint
    }
}

private func receiveWalletSyncCheckpoint(_ walletHeight: UInt64, _ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    Unmanaged<WalletSyncProgressContext>.fromOpaque(context).takeUnretainedValue().checkpoint(walletHeight)
}

private func receiveWalletSyncProgress(
    _ walletHeight: UInt64,
    _ daemonHeight: UInt64,
    _ context: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    Unmanaged<WalletSyncProgressContext>.fromOpaque(context).takeUnretainedValue().report(
        BitMonero.WalletSyncProgress(walletHeight: walletHeight, daemonHeight: daemonHeight)
    )
}
#endif

public extension BitMonero {
    struct WalletInfo: Equatable, Sendable {
        public let address: String
        public let network: Network
        public let restoreHeight: UInt64
    }

    enum WalletError: Error, Equatable {
        case nativeLibraryUnavailable
        case walletAlreadyExists
        case walletNotFound
        case credentialUnavailable
        case invalidRecoveryPhrase
        case invalidDaemonAddress
        case invalidDestinationAddress
        case invalidTransferAmount
        case invalidSignedTransaction
        case networkUnavailable
        case walletOperationFailed
        case panicRecoveryPending
    }

    struct WalletSnapshot: Equatable, Sendable {
        public let balance: UInt64
        public let unlockedBalance: UInt64
        public let walletHeight: UInt64
        public let daemonHeight: UInt64
        public let isSynchronized: Bool
        public let transactionsTruncated: Bool
        public let transactions: [TransactionSnapshot]

        public init(
            balance: UInt64,
            unlockedBalance: UInt64,
            walletHeight: UInt64,
            daemonHeight: UInt64,
            isSynchronized: Bool,
            transactionsTruncated: Bool,
            transactions: [TransactionSnapshot]
        ) {
            self.balance = balance
            self.unlockedBalance = unlockedBalance
            self.walletHeight = walletHeight
            self.daemonHeight = daemonHeight
            self.isSynchronized = isSynchronized
            self.transactionsTruncated = transactionsTruncated
            self.transactions = transactions
        }

        /// Finds a successful incoming wallet record by the transaction hash
        /// announced by the peer. Pending and failed sends are never receipts.
        public func incomingTransaction(matching transactionID: String) -> TransactionSnapshot? {
            let canonicalID = transactionID.lowercased()
            return transactions.first {
                $0.isIncoming && !$0.isFailed && $0.id.lowercased() == canonicalID
            }
        }
    }

    /// Current wallet and daemon heights reported while a sync or rescan runs.
    struct WalletSyncProgress: Equatable, Sendable {
        public let walletHeight: UInt64
        public let daemonHeight: UInt64

        public init(walletHeight: UInt64, daemonHeight: UInt64) {
            self.walletHeight = walletHeight
            self.daemonHeight = daemonHeight
        }
    }

    struct TransactionSnapshot: Equatable, Sendable, Identifiable {
        public let id: String
        public let amount: UInt64
        public let fee: UInt64
        public let blockHeight: UInt64
        public let confirmations: UInt64
        public let timestamp: Int64
        public let isIncoming: Bool
        public let isPending: Bool
        public let isFailed: Bool

        public init(
            id: String,
            amount: UInt64,
            fee: UInt64,
            blockHeight: UInt64,
            confirmations: UInt64,
            timestamp: Int64,
            isIncoming: Bool,
            isPending: Bool,
            isFailed: Bool
        ) {
            self.id = id
            self.amount = amount
            self.fee = fee
            self.blockHeight = blockHeight
            self.confirmations = confirmations
            self.timestamp = timestamp
            self.isIncoming = isIncoming
            self.isPending = isPending
            self.isFailed = isFailed
        }
    }

    struct PreparedTransaction: Equatable, Sendable {
        public let id: String
        public let amount: UInt64
        public let fee: UInt64
        public let base64: String

        public init(id: String, amount: UInt64, fee: UInt64, base64: String) {
            self.id = id
            self.amount = amount
            self.fee = fee
            self.base64 = base64
        }
    }

    final class WalletStore: Sendable {
        public struct Credentials: Sendable {
            let load: @Sendable () throws -> Data?
            let save: @Sendable (Data) throws -> Void
            let delete: @Sendable () throws -> Void

            /// The save operation must finish persisting the credential before it returns.
            public init(
                load: @escaping @Sendable () throws -> Data?,
                save: @escaping @Sendable (Data) throws -> Void,
                delete: @escaping @Sendable () throws -> Void = {}
            ) {
                self.load = load
                self.save = save
                self.delete = delete
            }
        }

        private enum Operation: Sendable {
            case create
            case open
            case restore(seed: String, height: UInt64)
        }

        private struct Access {
            var generation: UInt64 = 0
            var suspended = false
        }

        private enum RestoreSyncState {
            case rescan(UInt64)
            case synchronize
        }

        private let directory: URL
        private let credentials: Credentials
        private static let queue = DispatchQueue(label: "chat.bitchat.monero.wallet", qos: .userInitiated)
        private let access = OSAllocatedUnfairLock(initialState: Access())

        private var active: URL { directory.appendingPathComponent("active", isDirectory: true) }
        private var staging: URL { directory.appendingPathComponent("staging", isDirectory: true) }
        private var previous: URL { directory.appendingPathComponent("previous", isDirectory: true) }
        private var pendingRestoreScan: URL { active.appendingPathComponent("pending-restore-scan") }

        public init(directory: URL, credentials: Credentials) {
            self.directory = directory
            self.credentials = credentials
        }

        public func create(network: Network) async throws -> WalletInfo {
            try await perform { try self.provision(.create, network: network) }
        }

        public func restore(seed: String, network: Network, restoreHeight: UInt64) async throws -> WalletInfo {
            guard seed.utf8.count <= 1024, !seed.utf8.contains(0) else {
                throw WalletError.invalidRecoveryPhrase
            }
            let phrase = seed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !phrase.isEmpty else { throw WalletError.invalidRecoveryPhrase }
            let scanStartHeight = Self.restoreScanStartHeight(restoreHeight)
            return try await perform {
                try self.provision(.restore(seed: phrase, height: scanStartHeight), network: network)
            }
        }

        /// Restore into a protected staging directory, then replace the active wallet.
        public func replace(seed: String, network: Network, restoreHeight: UInt64) async throws -> WalletInfo {
            guard seed.utf8.count <= 1024, !seed.utf8.contains(0) else {
                throw WalletError.invalidRecoveryPhrase
            }
            let phrase = seed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !phrase.isEmpty else { throw WalletError.invalidRecoveryPhrase }
            let scanStartHeight = Self.restoreScanStartHeight(restoreHeight)
            return try await perform {
                try self.replaceExistingWallet(seed: phrase, network: network, restoreHeight: scanStartHeight)
            }
        }

        /// Removes the wallet files and their Keychain password in one serialized operation.
        public func delete() async throws {
            try await perform {
                guard FileManager.default.fileExists(atPath: self.active.path) else {
                    throw WalletError.walletNotFound
                }
                try Self.removeIfPresent(self.directory)
                try self.credentials.delete()
            }
        }

        public func open() async throws -> WalletInfo {
            try await perform {
                try self.recoverInterruptedReplacement()
                return try self.readExistingWallet { path, password, network in
                    try Self.walletInfo(.open, path: path, password: password, network: network)
                }
            }
        }

        /// Checks whether a local wallet is present without opening native wallet files.
        /// This lets the UI offer an explicit replacement when opening the existing
        /// wallet fails, while keeping the current wallet untouched until replacement
        /// restore has completed successfully.
        public func walletExists() async throws -> Bool {
            try await perform {
                try self.recoverInterruptedReplacement()
                return FileManager.default.fileExists(atPath: self.active.appendingPathComponent("wallet.keys").path)
                    && FileManager.default.fileExists(atPath: self.active.appendingPathComponent("network").path)
            }
        }

        /// Synchronizes through the explicitly supplied HTTPS daemon. A SOCKS5
        /// endpoint routes the connection through the app's ready Tor client.
        public func synchronize(
            daemonAddress: String,
            socksProxyAddress incomingSOCKSProxyAddress: String? = nil,
            progress: (@Sendable (WalletSyncProgress) -> Void)? = nil
        ) async throws -> WalletSnapshot {
            guard let normalizedDaemonAddress = Self.normalizedSecureDaemonAddress(daemonAddress) else {
                throw WalletError.invalidDaemonAddress
            }
            if let incomingSOCKSProxyAddress, !Self.isValidSOCKS5Address(incomingSOCKSProxyAddress) {
                throw WalletError.invalidDaemonAddress
            }
            let nativeSOCKSProxyAddress: String
            if let incomingSOCKSProxyAddress {
                nativeSOCKSProxyAddress = incomingSOCKSProxyAddress
            } else {
                nativeSOCKSProxyAddress = ""
            }
            #if canImport(BitMoneroNative)
            let progressContext = WalletSyncProgressContext(
                report: progress ?? { _ in },
                checkpoint: { _ in }
            )
            #endif
            return try await perform {
                try self.readExistingWallet { path, password, network in
                    #if canImport(BitMoneroNative)
                    let pendingRestoreState = try self.pendingRestoreSyncState()
                    if let pendingRestoreState, case .rescan(let restoreHeight) = pendingRestoreState {
                        let progressCallback: bitmonero_wallet_sync_progress_callback? =
                            progressContext == nil ? nil : receiveWalletSyncProgress
                        let progressPointer = Unmanaged.passUnretained(progressContext).toOpaque()
                        let rescanSucceeded = normalizedDaemonAddress.withCString { daemon in
                            nativeSOCKSProxyAddress.withCString { proxy in
                                bitmonero_wallet_rescan(
                                    path, password, network.rawValue, daemon, proxy, restoreHeight,
                                    progressCallback, progressPointer,
                                    receiveWalletSyncCheckpoint, progressPointer
                                )
                            }
                        }
                        guard rescanSucceeded else { throw WalletError.walletOperationFailed }
                        try self.markRestoreRescanComplete()
                    }
                    var snapshot = bitmonero_wallet_snapshot()
                    var transactions = [bitmonero_wallet_transaction](repeating: bitmonero_wallet_transaction(), count: 100)
                    var transactionCount = 0
                    let progressCallback: bitmonero_wallet_sync_progress_callback? =
                        progressContext == nil ? nil : receiveWalletSyncProgress
                    let progressPointer = Unmanaged.passUnretained(progressContext).toOpaque()
                    let success = transactions.withUnsafeMutableBufferPointer { buffer in
                        normalizedDaemonAddress.withCString { daemon in
                            nativeSOCKSProxyAddress.withCString { proxy in
                                bitmonero_wallet_sync(
                                    path, password, network.rawValue, daemon, proxy, &snapshot,
                                    buffer.baseAddress!, buffer.count, &transactionCount,
                                    progressCallback, progressPointer,
                                    receiveWalletSyncCheckpoint, progressPointer
                                )
                            }
                        }
                    }
                    guard success else { throw WalletError.walletOperationFailed }
                    let result = WalletSnapshot(
                        balance: snapshot.balance,
                        unlockedBalance: snapshot.unlocked_balance,
                        walletHeight: snapshot.wallet_height,
                        daemonHeight: snapshot.daemon_height,
                        isSynchronized: snapshot.synchronized,
                        transactionsTruncated: snapshot.transactions_truncated,
                        transactions: transactions.prefix(transactionCount).map { transaction in
                            let id = withUnsafeBytes(of: transaction.transaction_id) {
                                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
                            }
                            return TransactionSnapshot(
                                id: id,
                                amount: transaction.amount,
                                fee: transaction.fee,
                                blockHeight: transaction.block_height,
                                confirmations: transaction.confirmations,
                                timestamp: transaction.timestamp,
                                isIncoming: transaction.direction == 0,
                                isPending: transaction.pending,
                                isFailed: transaction.failed
                            )
                        }
                    )
                    if pendingRestoreState != nil, result.isSynchronized {
                        try self.clearPendingRestoreScan()
                    }
                    return result
                    #else
                    throw WalletError.nativeLibraryUnavailable
                    #endif
                }
            }
        }

        /// Rebuilds wallet history from its stored restore height. The scan can
        /// take a long time because it must examine blocks again.
        public func rescan(
            restoreHeight: UInt64,
            daemonAddress: String,
            socksProxyAddress incomingSOCKSProxyAddress: String? = nil,
            progress: (@Sendable (WalletSyncProgress) -> Void)? = nil
        ) async throws {
            guard let normalizedDaemonAddress = Self.normalizedSecureDaemonAddress(daemonAddress) else {
                throw WalletError.invalidDaemonAddress
            }
            if let incomingSOCKSProxyAddress, !Self.isValidSOCKS5Address(incomingSOCKSProxyAddress) {
                throw WalletError.invalidDaemonAddress
            }
            let nativeSOCKSProxyAddress: String
            if let incomingSOCKSProxyAddress {
                nativeSOCKSProxyAddress = incomingSOCKSProxyAddress
            } else {
                nativeSOCKSProxyAddress = ""
            }
            #if canImport(BitMoneroNative)
            let progressContext = WalletSyncProgressContext(
                report: progress ?? { _ in },
                checkpoint: { [weak self] _ in
                    guard let self else { return }
                    try? self.markRestoreRescanComplete()
                }
            )
            #endif
            try await perform {
                try self.readExistingWallet { path, password, network in
                    #if canImport(BitMoneroNative)
                    try Self.writeRestoreHeight(restoreHeight, in: self.active)
                    try Self.writePendingRestoreScan(restoreHeight, in: self.active)
                    let progressCallback: bitmonero_wallet_sync_progress_callback? =
                        progressContext == nil ? nil : receiveWalletSyncProgress
                    let progressPointer = Unmanaged.passUnretained(progressContext).toOpaque()
                    let success = normalizedDaemonAddress.withCString { daemon in
                        nativeSOCKSProxyAddress.withCString { proxy in
                            bitmonero_wallet_rescan(
                                path, password, network.rawValue, daemon, proxy, restoreHeight,
                                progressCallback, progressPointer,
                                receiveWalletSyncCheckpoint, progressPointer
                            )
                        }
                    }
                    guard success else { throw WalletError.walletOperationFailed }
                    try self.markRestoreRescanComplete()
                    #else
                    throw WalletError.nativeLibraryUnavailable
                    #endif
                }
            }
        }

        /// Builds a transfer without broadcasting it. The returned fee is the
        /// maximum the caller must approve before calling `send`.
        public func estimateTransfer(
            destinationAddress: String,
            amount: UInt64,
            daemonAddress: String,
            socksProxyAddress: String? = nil
        ) async throws -> BitMonero.TransferQuote {
            guard amount > 0 else { throw WalletError.invalidTransferAmount }
            guard let normalizedDaemonAddress = Self.normalizedSecureDaemonAddress(daemonAddress) else {
                throw WalletError.invalidDaemonAddress
            }
            if let socksProxyAddress, !Self.isValidSOCKS5Address(socksProxyAddress) {
                throw WalletError.invalidDaemonAddress
            }
            return try await perform {
                try self.readExistingWallet { path, password, network in
                    guard BitMonero.isValidAddress(destinationAddress, network: network) else {
                        throw WalletError.invalidDestinationAddress
                    }
                    #if canImport(BitMoneroNative)
                    var quote = bitmonero_transfer_quote()
                    let success = normalizedDaemonAddress.withCString { daemon in
                        (socksProxyAddress ?? "").withCString { proxy in
                            destinationAddress.withCString { destination in
                                bitmonero_wallet_estimate_transfer(
                                    path, password, network.rawValue, daemon, proxy,
                                    destination, amount, &quote
                                )
                            }
                        }
                    }
                    guard success else { throw WalletError.walletOperationFailed }
                    return BitMonero.TransferQuote(amount: quote.amount, fee: quote.fee)
                    #else
                    throw WalletError.nativeLibraryUnavailable
                    #endif
                }
            }
        }

        /// Broadcasts only when the freshly constructed fee is at or below
        /// the fee ceiling the user approved from `estimateTransfer`.
        public func send(
            destinationAddress: String,
            amount: UInt64,
            maximumFee: UInt64,
            daemonAddress: String,
            socksProxyAddress: String? = nil
        ) async throws -> BitMonero.TransferReceipt {
            guard amount > 0 else { throw WalletError.invalidTransferAmount }
            guard let normalizedDaemonAddress = Self.normalizedSecureDaemonAddress(daemonAddress) else {
                throw WalletError.invalidDaemonAddress
            }
            if let socksProxyAddress, !Self.isValidSOCKS5Address(socksProxyAddress) {
                throw WalletError.invalidDaemonAddress
            }
            return try await perform {
                try self.readExistingWallet { path, password, network in
                    guard BitMonero.isValidAddress(destinationAddress, network: network) else {
                        throw WalletError.invalidDestinationAddress
                    }
                    #if canImport(BitMoneroNative)
                    var actualFee: UInt64 = 0
                    var ids = [CChar](repeating: 0, count: 65 * 10)
                    var transactionCount = 0
                    var walletStored = false
                    let capacity = ids.count
                    let success = ids.withUnsafeMutableBufferPointer { buffer in
                        normalizedDaemonAddress.withCString { daemon in
                            (socksProxyAddress ?? "").withCString { proxy in
                                destinationAddress.withCString { destination in
                                    bitmonero_wallet_send(
                                        path, password, network.rawValue, daemon, proxy, destination,
                                        amount, maximumFee, &actualFee, buffer.baseAddress!, capacity,
                                        &transactionCount, &walletStored
                                    )
                                }
                            }
                        }
                    }
                    guard success, transactionCount > 0, transactionCount <= 10 else {
                        throw WalletError.walletOperationFailed
                    }
                    let transactionIDs = (0..<transactionCount).map { index in
                        ids.withUnsafeBufferPointer { buffer in
                            let start = buffer.baseAddress!.advanced(by: index * 65)
                            return String(cString: start)
                        }
                    }
                    return BitMonero.TransferReceipt(
                        amount: amount,
                        fee: actualFee,
                        transactionIDs: transactionIDs,
                        walletStored: walletStored
                    )
                    #else
                    throw WalletError.nativeLibraryUnavailable
                    #endif
                }
            }
        }

        /// Prepares a signed transaction for a peer to broadcast. This signs
        /// locally but never broadcasts; the caller must send the returned
        /// Base64 blob over an authenticated channel and explain that the peer
        /// will broadcast it after confirmation.
        public func createSignedTransaction(
            destinationAddress: String,
            amount: UInt64,
            maximumFee: UInt64,
            daemonAddress: String,
            socksProxyAddress: String? = nil
        ) async throws -> BitMonero.PreparedTransaction {
            guard amount > 0 else { throw WalletError.invalidTransferAmount }
            guard let normalizedDaemonAddress = Self.normalizedSecureDaemonAddress(daemonAddress) else {
                throw WalletError.invalidDaemonAddress
            }
            if let socksProxyAddress, !Self.isValidSOCKS5Address(socksProxyAddress) {
                throw WalletError.invalidDaemonAddress
            }
            return try await perform {
                try self.readExistingWallet { path, password, network in
                    guard BitMonero.isValidAddress(destinationAddress, network: network) else {
                        throw WalletError.invalidDestinationAddress
                    }
                    #if canImport(BitMoneroNative)
                    let exportDirectory = self.directory.appendingPathComponent("transaction-exports", isDirectory: true)
                    try Self.removeIfPresent(exportDirectory)
                    try Self.protectDirectory(exportDirectory)
                    let transactionFile = exportDirectory.appendingPathComponent(UUID().uuidString + ".signed-tx")
                    var actualFee: UInt64 = 0
                    var transactionID = [CChar](repeating: 0, count: 65)
                    defer { try? FileManager.default.removeItem(at: transactionFile) }
                    let success = transactionID.withUnsafeMutableBufferPointer { idBuffer in
                        normalizedDaemonAddress.withCString { daemon in
                            (socksProxyAddress ?? "").withCString { proxy in
                                destinationAddress.withCString { destination in
                                    transactionFile.path.withCString { file in
                                        bitmonero_wallet_create_signed_transaction(
                                            path, password, network.rawValue, daemon, proxy,
                                            destination, amount, maximumFee, file, &actualFee,
                                            idBuffer.baseAddress!, idBuffer.count
                                        )
                                    }
                                }
                            }
                        }
                    }
                    guard success else { throw WalletError.walletOperationFailed }
                    let transactionData = try Data(contentsOf: transactionFile, options: [.mappedIfSafe])
                    guard !transactionData.isEmpty, transactionData.count <= 1_000_000 else {
                        throw WalletError.invalidSignedTransaction
                    }
                    let transactionIDString = transactionID.withUnsafeBufferPointer {
                        String(cString: $0.baseAddress!)
                    }
                    return BitMonero.PreparedTransaction(
                        id: transactionIDString,
                        amount: amount,
                        fee: actualFee,
                        base64: transactionData.base64EncodedString()
                    )
                    #else
                    throw WalletError.nativeLibraryUnavailable
                    #endif
                }
            }
        }

        /// Submits a Base64 encoded signed transaction file received out of band.
        /// The caller must obtain explicit user approval before calling this method.
        public func submitSignedTransaction(
            base64: String,
            daemonAddress: String,
            socksProxyAddress: String? = nil
        ) async throws {
            guard base64.utf8.count <= 1_500_000,
                  let transactionData = Data(base64Encoded: base64, options: []),
                  !transactionData.isEmpty,
                  transactionData.count <= 1_000_000 else {
                throw WalletError.invalidSignedTransaction
            }
            guard let normalizedDaemonAddress = Self.normalizedSecureDaemonAddress(daemonAddress) else {
                throw WalletError.invalidDaemonAddress
            }
            if let socksProxyAddress, !Self.isValidSOCKS5Address(socksProxyAddress) {
                throw WalletError.invalidDaemonAddress
            }

            try await perform {
                try self.readExistingWallet { path, password, network in
                    #if canImport(BitMoneroNative)
                    let importDirectory = self.directory.appendingPathComponent("transaction-imports", isDirectory: true)
                    try Self.protectDirectory(importDirectory)
                    let transactionFile = importDirectory.appendingPathComponent(UUID().uuidString + ".signed-tx")
                    var options: Data.WritingOptions = [.atomic]
                    #if os(iOS)
                    options.insert(.completeFileProtection)
                    #endif
                    try transactionData.write(to: transactionFile, options: options)
                    defer { try? FileManager.default.removeItem(at: transactionFile) }

                    let success = normalizedDaemonAddress.withCString { daemon in
                        (socksProxyAddress ?? "").withCString { proxy in
                            transactionFile.path.withCString { file in
                                bitmonero_wallet_submit_signed_transaction(
                                    path, password, network.rawValue, daemon, proxy, file
                                )
                            }
                        }
                    }
                    guard success else { throw WalletError.walletOperationFailed }
                    #else
                    throw WalletError.nativeLibraryUnavailable
                    #endif
                }
            }
        }

        /// Retrieves the recovery phrase for an explicit backup action.
        public func recoveryPhrase() async throws -> String {
            try await perform { try self.readExistingWallet(Self.readSeed) }
        }

        /// Invalidate older operations, drain native work, and erase the wallet
        /// files before the app sweeps the Keychain and commits its panic marker.
        public func wipeFilesForPanic() throws {
            access.withLock {
                $0.generation &+= 1
                $0.suspended = true
            }
            try Self.queue.sync { try Self.removeIfPresent(directory) }
        }

        public func resumeAfterPanic() {
            access.withLock { $0.suspended = false }
        }

        private func perform<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws -> Value {
            let token = try access.withLock { state in
                guard !state.suspended else { throw WalletError.panicRecoveryPending }
                return state.generation
            }
            return try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    do {
                        try self.checkAccess(token)
                        guard BitMonero.version != nil else { throw WalletError.nativeLibraryUnavailable }
                        let result = try operation()
                        try self.checkAccess(token)
                        continuation.resume(returning: result)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }

        private func checkAccess(_ token: UInt64) throws {
            try access.withLock { state in
                guard !state.suspended, state.generation == token else {
                    throw WalletError.panicRecoveryPending
                }
            }
        }

        private func provision(_ operation: Operation, network: Network) throws -> WalletInfo {
            guard !FileManager.default.fileExists(atPath: active.path) else { throw WalletError.walletAlreadyExists }
            let password = try passwordForWallet(createIfMissing: true)
            try Self.protectDirectory(directory)
            try Self.removeIfPresent(staging)
            try Self.protectDirectory(staging)
            do {
                let path = staging.appendingPathComponent("wallet").path
                let info = try Self.walletInfo(operation, path: path, password: password, network: network)
                var options: Data.WritingOptions = [.atomic]
                #if os(iOS)
                options.insert(.completeFileProtection)
                #endif
                try Data([network.rawValue]).write(to: staging.appendingPathComponent("network"), options: options)
                let restoreHeightToPersist: UInt64
                if case .restore(_, let restoreHeight) = operation {
                    try Self.writePendingRestoreScan(restoreHeight, in: staging)
                    restoreHeightToPersist = restoreHeight
                } else {
                    restoreHeightToPersist = 0
                }
                try Self.writeRestoreHeight(restoreHeightToPersist, in: staging)
                // Publish the wallet and its network together after the credential is durable.
                try FileManager.default.moveItem(at: staging, to: active)
                return info
            } catch {
                try? Self.removeIfPresent(staging)
                throw error
            }
        }

        private func replaceExistingWallet(seed: String, network: Network, restoreHeight: UInt64) throws -> WalletInfo {
            try recoverInterruptedReplacement()
            guard FileManager.default.fileExists(atPath: active.path) else { throw WalletError.walletNotFound }
            let password = try passwordForWallet(createIfMissing: false)
            try Self.protectDirectory(directory)
            try Self.removeIfPresent(staging)
            try Self.removeIfPresent(previous)
            try Self.protectDirectory(staging)
            do {
                let path = staging.appendingPathComponent("wallet").path
                let info = try Self.walletInfo(.restore(seed: seed, height: restoreHeight), path: path, password: password, network: network)
                var options: Data.WritingOptions = [.atomic]
                #if os(iOS)
                options.insert(.completeFileProtection)
                #endif
                try Data([network.rawValue]).write(to: staging.appendingPathComponent("network"), options: options)
                try Self.writePendingRestoreScan(restoreHeight, in: staging)
                try Self.writeRestoreHeight(restoreHeight, in: staging)
                try FileManager.default.moveItem(at: active, to: previous)
                do {
                    try FileManager.default.moveItem(at: staging, to: active)
                } catch {
                    try? FileManager.default.moveItem(at: previous, to: active)
                    throw error
                }
                try Self.removeIfPresent(previous)
                return info
            } catch {
                try? Self.removeIfPresent(staging)
                throw error
            }
        }

        private func recoverInterruptedReplacement() throws {
            guard !FileManager.default.fileExists(atPath: active.path),
                  FileManager.default.fileExists(atPath: previous.path) else { return }
            try FileManager.default.moveItem(at: previous, to: active)
        }

        private func pendingRestoreSyncState() throws -> RestoreSyncState? {
            guard FileManager.default.fileExists(atPath: pendingRestoreScan.path) else { return nil }
            let data = try Data(contentsOf: pendingRestoreScan)
            let value = String(decoding: data, as: UTF8.self)
            if value == "synchronize" { return .synchronize }
            guard value.hasPrefix("rescan:"),
                  let height = UInt64(value.dropFirst("rescan:".count)) else {
                throw WalletError.walletOperationFailed
            }
            return .rescan(height)
        }

        private func clearPendingRestoreScan() throws {
            guard FileManager.default.fileExists(atPath: pendingRestoreScan.path) else { return }
            try FileManager.default.removeItem(at: pendingRestoreScan)
        }

        private func markRestoreRescanComplete() throws {
            try Self.writeRestoreSyncState("synchronize", in: active)
        }

        private static func writePendingRestoreScan(_ height: UInt64, in directory: URL) throws {
            try writeRestoreSyncState("rescan:\(height)", in: directory)
        }

        static func writeRestoreHeight(_ height: UInt64, in directory: URL) throws {
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
            options.insert(.completeFileProtection)
            #endif
            try Data(String(height).utf8).write(to: directory.appendingPathComponent("restore-height"), options: options)
        }

        static func restoreHeight(forWalletPath path: String, fallback: UInt64) -> UInt64 {
            let metadataURL = URL(fileURLWithPath: path)
                .deletingLastPathComponent()
                .appendingPathComponent("restore-height")
            guard let data = try? Data(contentsOf: metadataURL),
                  let value = String(data: data, encoding: .utf8).flatMap(UInt64.init) else {
                return fallback
            }
            return value
        }

        private static func writeRestoreSyncState(_ state: String, in directory: URL) throws {
            var options: Data.WritingOptions = [.atomic]
            #if os(iOS)
            options.insert(.completeFileProtection)
            #endif
            let marker = directory.appendingPathComponent("pending-restore-scan")
            try Data(state.utf8).write(to: marker, options: options)
        }

        private func readExistingWallet<Value>(
            _ read: (String, String, Network) throws -> Value
        ) throws -> Value {
            let data: Data
            do {
                data = try Data(contentsOf: active.appendingPathComponent("network"))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                throw WalletError.walletNotFound
            }
            guard data.count == 1, let raw = data.first, let network = Network(rawValue: raw) else {
                throw WalletError.walletOperationFailed
            }
            let password = try passwordForWallet(createIfMissing: false)
            return try read(active.appendingPathComponent("wallet").path, password, network)
        }

        private func passwordForWallet(createIfMissing: Bool) throws -> String {
            let bytes: Data
            if let existing = try credentials.load() {
                guard existing.count == 32 else { throw WalletError.credentialUnavailable }
                bytes = existing
            } else {
                guard createIfMissing else { throw WalletError.credentialUnavailable }
                var generated = Data(count: 32)
                let count = generated.count
                let status = generated.withUnsafeMutableBytes {
                    SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!)
                }
                guard status == errSecSuccess else { throw WalletError.credentialUnavailable }
                try credentials.save(generated)
                bytes = generated
            }
            return bytes.map { String(format: "%02x", $0) }.joined()
        }

        private static func protectDirectory(_ directory: URL) throws {
            var attributes: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
            #if os(iOS)
            attributes[.protectionKey] = FileProtectionType.complete
            #endif
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: attributes)
            try FileManager.default.setAttributes(attributes, ofItemAtPath: directory.path)
            var directory = directory
            var resourceValues = URLResourceValues()
            resourceValues.isExcludedFromBackup = true
            try directory.setResourceValues(resourceValues)
        }

        private static func removeIfPresent(_ url: URL) throws {
            do {
                try FileManager.default.removeItem(at: url)
            } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
                // No wallet or staging directory remains at this path.
            }
        }

        private static func normalizedSecureDaemonAddress(_ value: String) -> String? {
            guard var components = URLComponents(string: value),
                  components.scheme?.lowercased() == "https",
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil,
                  components.query == nil, components.fragment == nil else { return nil }
            components.scheme = "https"
            return components.string
        }

        private static func isValidSOCKS5Address(_ value: String) -> Bool {
            guard let components = URLComponents(string: value),
                  components.scheme?.lowercased() == "socks5",
                  components.host == "127.0.0.1",
                  components.port == 39050,
                  components.path.isEmpty,
                  components.user == nil, components.password == nil,
                  components.query == nil, components.fragment == nil else { return false }
            return true
        }

        /// Match Android's birthday-height safety margin so an output mined just
        /// before the supplied height is still included in the restored wallet.
        private static func restoreScanStartHeight(_ birthdayHeight: UInt64) -> UInt64 {
            birthdayHeight > 100 ? birthdayHeight - 100 : 0
        }

        private static func walletInfo(
            _ operation: Operation,
            path: String,
            password: String,
            network: Network
        ) throws -> WalletInfo {
            #if canImport(BitMoneroNative)
            var info = bitmonero_wallet_info()
            let success: Bool
            switch operation {
            case .create:
                success = bitmonero_wallet_create(path, password, network.rawValue, &info)
            case .open:
                success = bitmonero_wallet_open(path, password, network.rawValue, &info)
            case .restore(let seed, let height):
                success = bitmonero_wallet_restore(path, password, network.rawValue, seed, height, &info)
            }
            guard success else { throw WalletError.walletOperationFailed }
            let address = withUnsafeBytes(of: info.address) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
            }
            return WalletInfo(
                address: address,
                network: network,
                restoreHeight: Self.restoreHeight(forWalletPath: path, fallback: info.restore_height)
            )
            #else
            throw WalletError.nativeLibraryUnavailable
            #endif
        }

        private static func readSeed(path: String, password: String, network: Network) throws -> String {
            #if canImport(BitMoneroNative)
            var buffer = [CChar](repeating: 0, count: 1024)
            let capacity = buffer.count
            defer { _ = buffer.withUnsafeMutableBytes { memset_s($0.baseAddress, capacity, 0, capacity) } }
            guard bitmonero_wallet_seed(path, password, network.rawValue, &buffer, capacity) else {
                throw WalletError.walletOperationFailed
            }
            return buffer.withUnsafeBytes { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
            #else
            throw WalletError.nativeLibraryUnavailable
            #endif
        }
    }
}
