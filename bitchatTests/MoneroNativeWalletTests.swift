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
        let sourceExists = try await source.walletExists()
        let destinationExists = try await destination.walletExists()
        XCTAssertTrue(sourceExists)
        XCTAssertFalse(destinationExists)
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
        let restoredWalletExists = try await destination.walletExists()
        XCTAssertTrue(restoredWalletExists)
        XCTAssertEqual(restored.address, created.address)
        XCTAssertEqual(restored.restoreHeight, 123_456)
        let reopenedRestored = try await destination.open()
        XCTAssertEqual(reopenedRestored, restored)
    }

    func testNativeWalletReplacementPreservesExistingWalletOnFailure() async throws {
        let (wallet, walletDirectory) = makeStore()
        let (source, sourceDirectory) = makeStore()
        defer {
            try? FileManager.default.removeItem(at: walletDirectory)
            try? FileManager.default.removeItem(at: sourceDirectory)
        }

        let existing = try await wallet.create(network: .testnet)
        let replacement = try await source.create(network: .stagenet)
        let phrase = try await source.recoveryPhrase()

        do {
            _ = try await wallet.replace(seed: "invalid wallet words", network: .stagenet, restoreHeight: 99)
            XCTFail("An invalid recovery phrase must fail")
        } catch let error as BitMonero.WalletError {
            XCTAssertEqual(error, .walletOperationFailed)
        }
        let preserved = try await wallet.open()
        XCTAssertEqual(preserved, existing)

        let restored = try await wallet.replace(seed: phrase, network: .stagenet, restoreHeight: 99)
        XCTAssertEqual(restored.address, replacement.address)
        XCTAssertEqual(restored.network, .stagenet)
        XCTAssertEqual(restored.restoreHeight, 99)
        let reopened = try await wallet.open()
        XCTAssertEqual(reopened, restored)
    }

    func testTransfersRejectInvalidAmountAddressAndInsecureDaemon() async throws {
        XCTAssertEqual(BitMonero.version, "0.18.5.4")
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let created = try await wallet.create(network: .testnet)

        do {
            _ = try await wallet.estimateTransfer(
                destinationAddress: created.address,
                amount: 0,
                daemonAddress: "https://daemon.example"
            )
            XCTFail("A zero amount must not produce a transfer quote")
        } catch let error as BitMonero.WalletError {
            XCTAssertEqual(error, .invalidTransferAmount)
        }

        do {
            _ = try await wallet.estimateTransfer(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                daemonAddress: "https://daemon.example"
            )
            XCTFail("An invalid address must not produce a transfer quote")
        } catch let error as BitMonero.WalletError {
            XCTAssertEqual(error, .invalidDestinationAddress)
        }

        do {
            _ = try await wallet.send(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                maximumFee: 0,
                daemonAddress: "https://daemon.example"
            )
            XCTFail("An invalid address must not broadcast")
        } catch let error as BitMonero.WalletError {
            XCTAssertEqual(error, .invalidDestinationAddress)
        }

        do {
            _ = try await wallet.estimateTransfer(
                destinationAddress: created.address,
                amount: 1,
                daemonAddress: "http://daemon.example"
            )
            XCTFail("A non-HTTPS daemon must not be used for transfers")
        } catch let error as BitMonero.WalletError {
            XCTAssertEqual(error, .invalidDaemonAddress)
        }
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
