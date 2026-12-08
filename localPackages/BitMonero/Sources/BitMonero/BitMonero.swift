#if canImport(BitMoneroNative)
import BitMoneroNative
#endif

public enum BitMonero {
    public enum Network: UInt8, Sendable {
        case mainnet = 0
        case testnet = 1
        case stagenet = 2
    }

    public enum NetworkRoute: Equatable, Sendable {
        case direct
        case torSocks5(String)

        public static let torSOCKS5Address = "socks5://127.0.0.1:39050"

        public static func resolve(
            activationAllowed: Bool,
            torRequired: Bool,
            torReady: Bool,
            socksProxyAddress: String
        ) throws -> NetworkRoute {
            guard activationAllowed else { throw WalletError.networkUnavailable }
            guard torRequired else { return .direct }
            guard torReady, socksProxyAddress == torSOCKS5Address else {
                throw WalletError.networkUnavailable
            }
            return .torSocks5(socksProxyAddress)
        }
    }

    public struct TransferQuote: Equatable, Sendable {
        public let amount: UInt64
        public let fee: UInt64

        public init(amount: UInt64, fee: UInt64) {
            self.amount = amount
            self.fee = fee
        }
    }

    public struct TransferReceipt: Equatable, Sendable {
        public let amount: UInt64
        public let fee: UInt64
        public let transactionIDs: [String]
        public let walletStored: Bool

        public init(amount: UInt64, fee: UInt64, transactionIDs: [String], walletStored: Bool) {
            self.amount = amount
            self.fee = fee
            self.transactionIDs = transactionIDs
            self.walletStored = walletStored
        }
    }

    public static var version: String? {
        #if canImport(BitMoneroNative)
        return String(cString: bitmonero_version())
        #else
        return nil
        #endif
    }

    public static func isValidAddress(_ address: String, network: Network) -> Bool {
        #if canImport(BitMoneroNative)
        guard !address.utf8.contains(0) else { return false }
        return address.withCString { bitmonero_address_is_valid($0, network.rawValue) }
        #else
        return false
        #endif
    }
}
