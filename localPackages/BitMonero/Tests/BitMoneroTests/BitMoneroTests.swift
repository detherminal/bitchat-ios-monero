import BitMonero
import Foundation
import Testing

struct BitMoneroTests {
    @Test func validatesAnUpstreamTestnetFixtureWhenLinked() throws {
        // From Monero v0.18.5.4 tests/unit_tests/uri.cpp.
        let address = "9tTLtauaEKSj7xoVXytVH32R1pLZBk4VV4mZFGEh4wkXhDWqw1soPyf3fGixf1kni31VznEZkWNEza9d5TvjWwq5PaohYHC"
        if BitMonero.version == nil, ProcessInfo.processInfo.environment["BITMONERO_REQUIRE_NATIVE"] != "1" {
            #expect(!BitMonero.isValidAddress(address, network: .testnet))
            return
        }

        #expect(BitMonero.version == "0.18.5.4")
        #expect(BitMonero.isValidAddress(address, network: .testnet))
        #expect(!BitMonero.isValidAddress(address, network: .mainnet))
        #expect(!BitMonero.isValidAddress("invalid", network: .testnet))
        #expect(!BitMonero.isValidAddress(address + "\0suffix", network: .testnet))
    }
}
