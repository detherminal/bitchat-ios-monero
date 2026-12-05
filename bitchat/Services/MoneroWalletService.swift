#if os(iOS) && canImport(BitMonero)
import BitMonero
import Foundation
import Security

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
