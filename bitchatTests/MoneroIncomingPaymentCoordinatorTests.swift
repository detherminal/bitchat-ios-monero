import BitFoundation
import Foundation
import Testing
@testable import bitchat

struct MoneroIncomingPaymentCoordinatorTests {
    @Test @MainActor func sendsOneReceiptForDuplicateAnnouncements() async throws {
        let peer = PeerID(hexData: Data(repeating: 0x12, count: 32))
        let txID = String(repeating: "a", count: 64)
        var lookupCount = 0
        var sentMessages: [(String, PeerID)] = []
        let coordinator = MoneroIncomingPaymentCoordinator(
            daemonAddress: { "https://daemon.example" },
            lookup: { transactionID, daemonAddress in
                lookupCount += 1
                #expect(transactionID == txID)
                #expect(daemonAddress == "https://daemon.example")
                return .init(
                    txID: txID,
                    amountAtomic: 123,
                    confirmations: 2,
                    blockHeight: 99,
                    timestampMillis: 1_700_000_000_000
                )
            },
            sendMessage: { content, peerID in sentMessages.append((content, peerID)) }
        )
        let announcement = MoneroMessageCodec.Announcement(
            txID: txID,
            amountAtomic: 123,
            destinationAddress: String(repeating: "4", count: 95),
            timestampMillis: 1_700_000_000_000,
            blockHeight: 99
        )

        coordinator.received(announcement, from: peer)
        coordinator.received(announcement, from: peer)
        try await Task.sleep(for: .milliseconds(100))
        coordinator.cancelAll()

        #expect(lookupCount == 1)
        #expect(sentMessages.count == 1)
        #expect(sentMessages.first?.1 == peer)
        #expect(sentMessages.first?.0.hasPrefix("[MONERO_TX_FOUND]") == true)
    }

    @Test @MainActor func waitsUntilTheUserHasConfiguredADaemon() async throws {
        let peer = PeerID(hexData: Data(repeating: 0x34, count: 32))
        var lookupCount = 0
        var sendCount = 0
        let coordinator = MoneroIncomingPaymentCoordinator(
            daemonAddress: { nil },
            lookup: { _, _ in
                lookupCount += 1
                return nil
            },
            sendMessage: { _, _ in sendCount += 1 }
        )
        coordinator.received(
            MoneroMessageCodec.Announcement(
                txID: String(repeating: "c", count: 64),
                amountAtomic: 1,
                destinationAddress: String(repeating: "4", count: 95),
                timestampMillis: 1_700_000_000_000,
                blockHeight: nil
            ),
            from: peer
        )
        try await Task.sleep(for: .milliseconds(50))
        coordinator.cancelAll()

        #expect(lookupCount == 0)
        #expect(sendCount == 0)
    }
}
