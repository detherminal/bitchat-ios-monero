@testable import BitMonero
import Foundation
import os
import Testing

struct WalletStoreTests {
    private typealias WalletError = BitMonero.WalletError

    @Test func restoreHeightSurvivesWalletReopenMetadataRead() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BitMoneroRestoreHeight-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let walletPath = directory.appendingPathComponent("wallet").path
        try BitMonero.WalletStore.writeRestoreHeight(3_781_233, in: directory)

        #expect(BitMonero.WalletStore.restoreHeight(forWalletPath: walletPath, fallback: 0) == 3_781_233)
        #expect(BitMonero.WalletStore.restoreHeight(forWalletPath: walletPath, fallback: 42) == 3_781_233)
    }

    @Test func networkRouteFailsClosedUntilTheConfiguredPathIsAvailable() throws {
        #expect(throws: WalletError.networkUnavailable) {
            try BitMonero.NetworkRoute.resolve(
                activationAllowed: false,
                torRequired: false,
                torReady: false,
                socksProxyAddress: BitMonero.NetworkRoute.torSOCKS5Address
            )
        }
        #expect(throws: WalletError.networkUnavailable) {
            try BitMonero.NetworkRoute.resolve(
                activationAllowed: true,
                torRequired: true,
                torReady: false,
                socksProxyAddress: BitMonero.NetworkRoute.torSOCKS5Address
            )
        }
        #expect(try BitMonero.NetworkRoute.resolve(
            activationAllowed: true,
            torRequired: false,
            torReady: false,
            socksProxyAddress: BitMonero.NetworkRoute.torSOCKS5Address
        ) == .direct)
        #expect(try BitMonero.NetworkRoute.resolve(
            activationAllowed: true,
            torRequired: true,
            torReady: true,
            socksProxyAddress: BitMonero.NetworkRoute.torSOCKS5Address
        ) == .torSocks5(BitMonero.NetworkRoute.torSOCKS5Address))
        #expect(throws: WalletError.networkUnavailable) {
            try BitMonero.NetworkRoute.resolve(
                activationAllowed: true,
                torRequired: true,
                torReady: true,
                socksProxyAddress: "socks5://proxy.example:9050"
            )
        }
    }

    @Test func rejectsInsecureNodeAndNonlocalProxyBeforeWalletAccess() async throws {
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.synchronize(daemonAddress: "http://node.example:18081")
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.synchronize(
                daemonAddress: "https://node.example:18081",
                socksProxyAddress: "socks5://proxy.example:9050"
            )
        }
    }

    @Test func rescanRejectsInsecureNodeAndNonlocalProxyBeforeWalletAccess() async throws {
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.rescan(restoreHeight: 0, daemonAddress: "http://node.example:18081")
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.rescan(
                restoreHeight: 0,
                daemonAddress: "https://node.example:18081",
                socksProxyAddress: "socks5://proxy.example:9050"
            )
        }
    }

    @Test func signedTransactionImportRejectsMalformedDataAndInsecureNodeBeforeWalletAccess() async throws {
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        await #expect(throws: WalletError.invalidSignedTransaction) {
            try await wallet.submitSignedTransaction(base64: "not base64", daemonAddress: "https://node.example")
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.submitSignedTransaction(
                base64: Data([1, 2, 3]).base64EncodedString(),
                daemonAddress: "http://node.example"
            )
        }
    }

    @Test func signedTransactionPreparationRejectsAmountAndRouteBeforeWalletAccess() async throws {
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        await #expect(throws: WalletError.invalidTransferAmount) {
            try await wallet.createSignedTransaction(
                destinationAddress: "not-a-monero-address",
                amount: 0,
                maximumFee: 0,
                daemonAddress: "https://node.example"
            )
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.createSignedTransaction(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                maximumFee: 0,
                daemonAddress: "http://node.example"
            )
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.createSignedTransaction(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                maximumFee: 0,
                daemonAddress: "https://node.example",
                socksProxyAddress: "socks5://proxy.example:9050"
            )
        }
    }

    @Test func transferQuoteAndSendRejectInvalidAmountAddressAndDaemonBeforeBroadcast() async throws {
        guard BitMonero.version != nil else { return }
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let created = try await wallet.create(network: .testnet)

        await #expect(throws: WalletError.invalidTransferAmount) {
            try await wallet.estimateTransfer(
                destinationAddress: created.address,
                amount: 0,
                daemonAddress: "https://daemon.example"
            )
        }
        await #expect(throws: WalletError.invalidDestinationAddress) {
            try await wallet.estimateTransfer(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                daemonAddress: "https://daemon.example"
            )
        }
        await #expect(throws: WalletError.invalidDestinationAddress) {
            try await wallet.send(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                maximumFee: 0,
                daemonAddress: "https://daemon.example"
            )
        }
        await #expect(throws: WalletError.invalidTransferAmount) {
            try await wallet.createSignedTransaction(
                destinationAddress: created.address,
                amount: 0,
                maximumFee: 0,
                daemonAddress: "https://daemon.example"
            )
        }
        await #expect(throws: WalletError.invalidDestinationAddress) {
            try await wallet.createSignedTransaction(
                destinationAddress: "not-a-monero-address",
                amount: 1,
                maximumFee: 0,
                daemonAddress: "https://daemon.example"
            )
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.estimateTransfer(
                destinationAddress: created.address,
                amount: 1,
                daemonAddress: "http://daemon.example"
            )
        }
        await #expect(throws: WalletError.invalidDaemonAddress) {
            try await wallet.createSignedTransaction(
                destinationAddress: created.address,
                amount: 1,
                maximumFee: 0,
                daemonAddress: "http://daemon.example"
            )
        }
    }

    @Test func createsReopensAndRestoresAnIsolatedWallet() async throws {
        guard BitMonero.version != nil else { return }
        let (source, sourceDirectory) = makeStore()
        let (destination, destinationDirectory) = makeStore()
        defer {
            try? FileManager.default.removeItem(at: sourceDirectory)
            try? FileManager.default.removeItem(at: destinationDirectory)
        }

        let created = try await source.create(network: .testnet)
        #expect(try await source.walletExists())
        #expect(!(try await destination.walletExists()))
        #expect(BitMonero.isValidAddress(created.address, network: .testnet))
        #expect(try await source.open() == created)
        let seed = try await source.recoveryPhrase()
        #expect(seed.split(separator: " ").count == 25)

        let restored = try await destination.restore(seed: seed + "\n", network: .testnet, restoreHeight: 123_456)
        #expect(try await destination.walletExists())
        #expect(restored.address == created.address)
        #expect(restored.restoreHeight == 123_356)
        #expect(try await destination.open() == restored)

        await #expect(throws: WalletError.walletAlreadyExists) {
            try await destination.restore(seed: seed, network: .testnet, restoreHeight: 1)
        }
        #expect(try await destination.open() == restored)
    }

    @Test func failedRecoveryDoesNotPublishAWalletAndCanBeRetried() async throws {
        guard BitMonero.version != nil else { return }
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        await #expect(throws: WalletError.walletOperationFailed) {
            try await wallet.restore(seed: "invalid wallet words", network: .stagenet, restoreHeight: 42)
        }
        await #expect(throws: WalletError.walletNotFound) {
            try await wallet.open()
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent("staging").path))
        let created = try await wallet.create(network: .stagenet)
        #expect(BitMonero.isValidAddress(created.address, network: .stagenet))
    }

    @Test func deleteRemovesWalletAndCredentialAndAllowsRecreation() async throws {
        guard BitMonero.version != nil else { return }
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        let created = try await wallet.create(network: .testnet)
        #expect(try await wallet.open() == created)
        try await wallet.delete()
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        await #expect(throws: WalletError.walletNotFound) {
            try await wallet.open()
        }
        let recreated = try await wallet.create(network: .testnet)
        #expect(BitMonero.isValidAddress(recreated.address, network: .testnet))
    }

    @Test func failedReplacementKeepsExistingWalletAndSuccessfulReplacementSwapsIt() async throws {
        guard BitMonero.version != nil else { return }
        let (wallet, directory) = makeStore()
        let (source, sourceDirectory) = makeStore()
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: sourceDirectory)
        }

        let existing = try await wallet.create(network: .testnet)
        let replacement = try await source.create(network: .stagenet)
        let replacementSeed = try await source.recoveryPhrase()

        await #expect(throws: WalletError.walletOperationFailed) {
            try await wallet.replace(seed: "invalid wallet words", network: .stagenet, restoreHeight: 99)
        }
        #expect(try await wallet.open() == existing)

        let replaced = try await wallet.replace(seed: replacementSeed, network: .stagenet, restoreHeight: 99)
        #expect(replaced.address == replacement.address)
        #expect(replaced.network == .stagenet)
        #expect(replaced.restoreHeight == 0)
        #expect(try await wallet.open() == replaced)
    }

    @Test func panicErasesFilesAndBlocksWalletAccessUntilRecoveryCompletes() async throws {
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        if BitMonero.version != nil {
            _ = try await wallet.create(network: .testnet)
        } else {
            // Exercise the cleanup path even when the build has no native wallet engine.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        try wallet.wipeFilesForPanic()
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        await #expect(throws: WalletError.panicRecoveryPending) {
            try await wallet.create(network: .testnet)
        }
        try wallet.wipeFilesForPanic()
        wallet.resumeAfterPanic()
        if BitMonero.version != nil {
            await #expect(throws: WalletError.walletNotFound) {
                try await wallet.open()
            }
        }
    }

    @Test func unavailableCredentialDoesNotCreateWalletFiles() async throws {
        guard BitMonero.version != nil else { return }
        let directory = temporaryWalletDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wallet = BitMonero.WalletStore(directory: directory, credentials: .init(
            load: { throw WalletError.credentialUnavailable },
            save: { _ in Issue.record("An unreadable credential must never be replaced") }
        ))

        await #expect(throws: WalletError.credentialUnavailable) {
            try await wallet.create(network: .testnet)
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func concurrentCreationPublishesOneWallet() async throws {
        guard BitMonero.version != nil else { return }
        let (wallet, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }

        async let first = try? wallet.create(network: .testnet)
        async let second = try? wallet.create(network: .testnet)
        let created = await [first, second].compactMap { $0 }
        #expect(created.count == 1)
        #expect(try await wallet.open() == created.first)
    }

    private func temporaryWalletDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    private func makeStore() -> (BitMonero.WalletStore, URL) {
        let directory = temporaryWalletDirectory()
        let password = OSAllocatedUnfairLock(initialState: Data?.none)
        let credentials = BitMonero.WalletStore.Credentials(
            load: { password.withLock { $0 } },
            save: { data in password.withLock { $0 = data } },
            delete: { password.withLock { $0 = nil } }
        )
        return (.init(directory: directory, credentials: credentials), directory)
    }

}
