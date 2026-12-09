#if os(iOS) && canImport(BitMonero)
import BitMonero
import Foundation
import Security
import Tor

enum MoneroWalletService {
    private static let keychain = KeychainManager.makeDefault()
    private static let account = "filePassword"
    private static let service = KeychainManager.moneroWalletService

    static let shared = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
        .first.map { directory in
            BitMonero.WalletStore(
                directory: directory.appendingPathComponent("MoneroWallet", isDirectory: true),
                credentials: .init(
                    load: { try loadPassword() },
                    save: { try savePassword($0) },
                    delete: { try deletePassword() }
                )
            )
        }

    static func create(network: BitMonero.Network) async throws -> BitMonero.WalletInfo {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.create(network: network)
    }

    static func open() async throws -> BitMonero.WalletInfo {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.open()
    }

    static func walletExists() async throws -> Bool {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.walletExists()
    }

    static func restore(seed: String, network: BitMonero.Network, restoreHeight: UInt64) async throws -> BitMonero.WalletInfo {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.restore(seed: seed, network: network, restoreHeight: restoreHeight)
    }

    static func replace(seed: String, network: BitMonero.Network, restoreHeight: UInt64) async throws -> BitMonero.WalletInfo {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.replace(seed: seed, network: network, restoreHeight: restoreHeight)
    }

    static func delete() async throws {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        try await wallet.delete()
    }

    static func recoveryPhrase() async throws -> String {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.recoveryPhrase()
    }

    static func addressMessage() async throws -> String {
        let info = try await open()
        guard let message = MoneroMessageCodec.encode(.address(info.address)) else {
            throw BitMonero.WalletError.walletOperationFailed
        }
        return message
    }

    static func incomingTransactionReceipt(
        transactionID: String,
        daemonAddress: String
    ) async throws -> MoneroMessageCodec.Receipt? {
        let snapshot = try await synchronize(daemonAddress: daemonAddress)
        return MoneroIncomingReceiptFactory.make(transactionID: transactionID, from: snapshot)
    }

    @MainActor
    static func estimateTransfer(
        destinationAddress: String,
        amount: UInt64,
        daemonAddress: String
    ) async throws -> BitMonero.TransferQuote {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await withAuthorizedSOCKSProxyAddress { proxy in
            try await wallet.estimateTransfer(
                destinationAddress: destinationAddress,
                amount: amount,
                daemonAddress: daemonAddress,
                socksProxyAddress: proxy
            )
        }
    }

    @MainActor
    static func sendTransfer(
        destinationAddress: String,
        amount: UInt64,
        maximumFee: UInt64,
        daemonAddress: String
    ) async throws -> BitMonero.TransferReceipt {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await withAuthorizedSOCKSProxyAddress { proxy in
            try await wallet.send(
                destinationAddress: destinationAddress,
                amount: amount,
                maximumFee: maximumFee,
                daemonAddress: daemonAddress,
                socksProxyAddress: proxy
            )
        }
    }

    @MainActor
    static func createSignedTransaction(
        destinationAddress: String,
        amount: UInt64,
        maximumFee: UInt64,
        daemonAddress: String
    ) async throws -> BitMonero.PreparedTransaction {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await withAuthorizedSOCKSProxyAddress { proxy in
            try await wallet.createSignedTransaction(
                destinationAddress: destinationAddress,
                amount: amount,
                maximumFee: maximumFee,
                daemonAddress: daemonAddress,
                socksProxyAddress: proxy
            )
        }
    }

    /// Broadcasts an imported signed transaction only after the chat UI's explicit confirmation.
    @MainActor
    static func submitSignedTransaction(base64: String, daemonAddress: String) async throws {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        try await withAuthorizedSOCKSProxyAddress { proxy in
            try await wallet.submitSignedTransaction(
                base64: base64,
                daemonAddress: daemonAddress,
                socksProxyAddress: proxy
            )
        }
    }

    /// Refreshes wallet balance and chain height only while the app's normal
    /// network gate is open. Tor preference is rechecked after bootstrap so a
    /// request never falls back to direct networking when Tor is required.
    @MainActor
    static func synchronize(
        daemonAddress: String,
        progress: (@Sendable (BitMonero.WalletSyncProgress) -> Void)? = nil
    ) async throws -> BitMonero.WalletSnapshot {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await withAuthorizedSOCKSProxyAddress { proxyAddress in
            try await wallet.synchronize(
                daemonAddress: daemonAddress,
                socksProxyAddress: proxyAddress,
                progress: progress
            )
        }
    }

    @MainActor
    static func rescan(
        restoreHeight: UInt64,
        daemonAddress: String,
        progress: (@Sendable (BitMonero.WalletSyncProgress) -> Void)? = nil
    ) async throws {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        try await withAuthorizedSOCKSProxyAddress { proxyAddress in
            try await wallet.rescan(
                restoreHeight: restoreHeight,
                daemonAddress: daemonAddress,
                socksProxyAddress: proxyAddress,
                progress: progress
            )
        }
    }

    @MainActor
    private static func withAuthorizedSOCKSProxyAddress<Value>(
        _ operation: @MainActor (String?) async throws -> Value
    ) async throws -> Value {
        let network = NetworkActivationService.shared
        guard let holdID = network.beginTemporaryUserInitiatedNetworkRequest() else {
            throw BitMonero.WalletError.networkUnavailable
        }
        defer { network.endTemporaryUserInitiatedNetworkRequest(holdID) }

        let torRequired = network.userTorEnabled
        let torReady = torRequired ? await TorManager.shared.awaitReady() : false
        let requestAllowed = network.isTemporaryUserInitiatedNetworkRequestAllowed(holdID)
        guard requestAllowed, network.userTorEnabled == torRequired else {
            throw BitMonero.WalletError.networkUnavailable
        }
        let route = try BitMonero.NetworkRoute.resolve(
            activationAllowed: requestAllowed,
            torRequired: torRequired,
            torReady: torReady,
            socksProxyAddress: TorManager.socksProxyAddress
        )
        let proxyAddress: String?
        switch route {
        case .direct: proxyAddress = nil
        case .torSocks5(let address): proxyAddress = address
        }
        return try await operation(proxyAddress)
    }

    private static func loadPassword() throws -> Data? {
        switch keychain.loadWithResult(key: account, service: service) {
        case .success(let password):
            return password
        case .itemNotFound:
            return nil
        default:
            throw BitMonero.WalletError.credentialUnavailable
        }
    }

    private static func savePassword(_ data: Data) throws {
        keychain.save(
            key: account,
            data: data,
            service: service,
            accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        )
        guard try loadPassword() == data else { throw BitMonero.WalletError.credentialUnavailable }
    }

    private static func deletePassword() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw BitMonero.WalletError.credentialUnavailable
        }
        guard case .itemNotFound = keychain.loadWithResult(key: account, service: service) else {
            throw BitMonero.WalletError.credentialUnavailable
        }
    }
}
#endif
