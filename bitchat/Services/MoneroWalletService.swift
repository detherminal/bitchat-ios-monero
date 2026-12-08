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
                credentials: .init(load: { try loadPassword() }, save: { try savePassword($0) })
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

    static func restore(seed: String, network: BitMonero.Network, restoreHeight: UInt64) async throws -> BitMonero.WalletInfo {
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }
        return try await wallet.restore(seed: seed, network: network, restoreHeight: restoreHeight)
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

    /// Refreshes wallet balance and chain height only while the app's normal
    /// network gate is open. Tor preference is rechecked after bootstrap so a
    /// request never falls back to direct networking when Tor is required.
    @MainActor
    static func synchronize(daemonAddress: String) async throws -> BitMonero.WalletSnapshot {
        guard NetworkActivationService.shared.activationAllowed else {
            throw BitMonero.WalletError.networkUnavailable
        }
        guard let wallet = shared else { throw BitMonero.WalletError.nativeLibraryUnavailable }

        let torRequired = NetworkActivationService.shared.userTorEnabled
        let torReady = torRequired ? await TorManager.shared.awaitReady() : false
        guard NetworkActivationService.shared.activationAllowed,
              NetworkActivationService.shared.userTorEnabled == torRequired else {
            throw BitMonero.WalletError.networkUnavailable
        }
        let route = try BitMonero.NetworkRoute.resolve(
            activationAllowed: NetworkActivationService.shared.activationAllowed,
            torRequired: torRequired,
            torReady: torReady,
            socksProxyAddress: TorManager.socksProxyAddress
        )
        let proxyAddress: String?
        switch route {
        case .direct: proxyAddress = nil
        case .torSocks5(let address): proxyAddress = address
        }
        return try await wallet.synchronize(
            daemonAddress: daemonAddress,
            socksProxyAddress: proxyAddress
        )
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
}
#endif
