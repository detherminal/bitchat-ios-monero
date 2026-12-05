#if os(iOS)
import BitMonero
import Foundation
import os
import XCTest

final class MoneroNativeWalletTests: XCTestCase {
    func testLinkedNativeWalletCanBeCreatedOpenedAndRestored() async throws {
        XCTAssertEqual(BitMonero.version, "0.18.5.4")

        let (source, sourceDirectory) = makeStore()
        let (destination, destinationDirectory) = makeStore()
        defer {
            if FileManager.default.fileExists(atPath: sourceDirectory.path) {
                try? FileManager.default.removeItem(at: sourceDirectory)
            }
            if FileManager.default.fileExists(atPath: destinationDirectory.path) {
                try? FileManager.default.removeItem(at: destinationDirectory)
            }
        }

        let created = try await source.create(network: .testnet)
        XCTAssertTrue(BitMonero.isValidAddress(created.address, network: .testnet))
        let reopened = try await source.open()
        XCTAssertEqual(reopened, created)

        let phrase = try await source.recoveryPhrase()
        XCTAssertEqual(phrase.split(whereSeparator: \.isWhitespace).count, 25)

        let restored = try await destination.restore(
            seed: phrase + "\n",
            network: .testnet,
            restoreHeight: 123_456
        )
        XCTAssertEqual(restored.address, created.address)
        XCTAssertEqual(restored.restoreHeight, 123_456)
        let reopenedRestored = try await destination.open()
        XCTAssertEqual(reopenedRestored, restored)
    }

    private func makeStore() -> (BitMonero.WalletStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let password = OSAllocatedUnfairLock(initialState: Data?.none)
        let credentials = BitMonero.WalletStore.Credentials(
            load: { password.withLock { $0 } },
            save: { data in password.withLock { $0 = data } }
        )
        return (.init(directory: directory, credentials: credentials), directory)
    }
}
#endif
