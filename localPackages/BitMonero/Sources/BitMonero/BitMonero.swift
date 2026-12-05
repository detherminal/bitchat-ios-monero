#if canImport(BitMoneroNative)
import BitMoneroNative
#endif

public enum BitMonero {
    public enum Network: UInt8, Sendable {
        case mainnet = 0
        case testnet = 1
        case stagenet = 2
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
