import BitFoundation
import Foundation
import Testing
@testable import bitchat

struct MoneroPendingLookupRecoveryTests {
    @Test
    func restoresOnlyUnacknowledgedIncomingDirectTransactionIDs() throws {
        let localPeerID = PeerID(hexData: Data(repeating: 0x11, count: 32))
        let remotePeerID = PeerID(hexData: Data(repeating: 0x22, count: 32))
        let unrelatedPeerID = PeerID(hexData: Data(repeating: 0x33, count: 32))
        let pendingID = String(repeating: "a", count: 64)
        let completedID = String(repeating: "b", count: 64)
        let selfSentID = String(repeating: "c", count: 64)
        let messages = [
            try privateMessage(
                .transactionID(announcement(pendingID)),
                sender: "Remote",
                peerID: remotePeerID
            ),
            try privateMessage(
                .transactionID(announcement(completedID)),
                sender: "Remote",
                peerID: remotePeerID
            ),
            try privateMessage(
                .transactionFound(receipt(completedID)),
                sender: "Remote",
                peerID: remotePeerID
            ),
            try privateMessage(
                .transactionID(announcement(selfSentID)),
                sender: "Me",
                peerID: localPeerID
            ),
            try privateMessage(
                .transactionFound(receipt(pendingID)),
                sender: "Me",
                peerID: localPeerID
            )
        ]

        let candidates = MoneroPendingLookupRecovery.candidates(
            in: [
                remotePeerID.id: messages,
                unrelatedPeerID.id: [
                    try privateMessage(
                        .transactionFound(receipt(pendingID)),
                        sender: "Unrelated",
                        peerID: unrelatedPeerID
                    )
                ]
            ],
            localPeerID: localPeerID
        )

        #expect(candidates == [
            .init(announcement: announcement(pendingID), peerID: remotePeerID)
        ])
    }

    private func privateMessage(
        _ message: MoneroMessageCodec.Message,
        sender: String,
        peerID: PeerID
    ) throws -> BitchatMessage {
        let content = try #require(MoneroMessageCodec.encode(message))
        return BitchatMessage(
            sender: sender,
            content: content,
            timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            isRelay: false,
            isPrivate: true,
            senderPeerID: peerID
        )
    }

    private func announcement(_ txID: String) -> MoneroMessageCodec.Announcement {
        .init(
            txID: txID,
            amountAtomic: 5,
            destinationAddress: String(repeating: "4", count: 95),
            timestampMillis: 1_700_000_000_000,
            blockHeight: nil
        )
    }

    private func receipt(_ txID: String) -> MoneroMessageCodec.Receipt {
        .init(
            txID: txID,
            amountAtomic: 5,
            confirmations: 1,
            blockHeight: 1,
            timestampMillis: 1_700_000_000_000
        )
    }
}
