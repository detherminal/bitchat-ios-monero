//
// MoneroIncomingPaymentCoordinator.swift
// bitchat
//
// This is free and unencumbered software released into the public domain.
//

#if os(iOS) && canImport(BitMonero)
import BitFoundation
import BitMonero
import Foundation

@MainActor
final class MoneroIncomingPaymentCoordinator {
    typealias ReceiptLookup = @MainActor (String, String) async throws -> MoneroMessageCodec.Receipt?
    typealias MessageSender = @MainActor (String, PeerID) -> Void

    private struct PendingLookup {
        let announcement: MoneroMessageCodec.Announcement
        var peers: Set<PeerID>
    }

    private let daemonAddress: () -> String?
    private let lookup: ReceiptLookup
    private let sendMessage: MessageSender
    private var pending: [String: PendingLookup] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    init(
        daemonAddress: @escaping () -> String? = { UserDefaults.standard.string(forKey: "monero.daemon.address") },
        lookup: @escaping ReceiptLookup = { transactionID, daemonAddress in
            try await MoneroWalletService.incomingTransactionReceipt(
                transactionID: transactionID,
                daemonAddress: daemonAddress
            )
        },
        sendMessage: @escaping MessageSender
    ) {
        self.daemonAddress = daemonAddress
        self.lookup = lookup
        self.sendMessage = sendMessage
    }

    func received(_ announcement: MoneroMessageCodec.Announcement, from peerID: PeerID) {
        let key = announcement.txID.lowercased()
        if var current = pending[key] {
            current.peers.insert(peerID)
            pending[key] = current
            return
        }

        pending[key] = PendingLookup(announcement: announcement, peers: [peerID])
        tasks[key] = Task { [weak self] in
            await self?.checkUntilFound(key: key)
        }
    }

    /// Rebuilds retry work from the app's existing encrypted private-chat
    /// history. Pending transaction IDs and destinations therefore survive a
    /// process restart without a second, less protected persistence store.
    func resumePendingLookups(
        in messagesByPeerID: [String: [BitchatMessage]],
        localPeerID: PeerID
    ) {
        for candidate in MoneroPendingLookupRecovery.candidates(
            in: messagesByPeerID,
            localPeerID: localPeerID
        ) {
            received(candidate.announcement, from: candidate.peerID)
        }
    }

    func cancelAll() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
        pending.removeAll()
    }

    private func checkUntilFound(key: String) async {
        var attempt = 0
        while !Task.isCancelled, let lookup = pending[key] {
            if let daemon = daemonAddress()?.trimmingCharacters(in: .whitespacesAndNewlines), !daemon.isEmpty {
                do {
                    if let receipt = try await self.lookup(lookup.announcement.txID, daemon),
                       let content = MoneroMessageCodec.encode(.transactionFound(receipt)),
                       !Task.isCancelled,
                       let currentPeers = pending[key]?.peers {
                        for peerID in currentPeers {
                            sendMessage(content, peerID)
                        }
                        pending.removeValue(forKey: key)
                        tasks.removeValue(forKey: key)
                        return
                    }
                } catch {
                    // Keep the announcement queued and retry through the same
                    // network activation and Tor policy on the next attempt.
                }
            }

            let delaySeconds = min(300, 5 * (1 << min(attempt, 6)))
            attempt += 1
            do {
                try await Task.sleep(for: .seconds(delaySeconds))
            } catch {
                return
            }
        }
        pending.removeValue(forKey: key)
        tasks.removeValue(forKey: key)
    }
}

enum MoneroIncomingReceiptFactory {
    static func make(
        transactionID: String,
        from snapshot: BitMonero.WalletSnapshot
    ) -> MoneroMessageCodec.Receipt? {
        guard let transaction = snapshot.incomingTransaction(matching: transactionID) else { return nil }
        let (timestampMillis, timestampOverflow) = transaction.timestamp.multipliedReportingOverflow(by: 1_000)
        guard let amount = Int64(exactly: transaction.amount),
              let blockHeight = Int64(exactly: transaction.blockHeight),
              let confirmations = Int64(exactly: transaction.confirmations),
              transaction.timestamp > 0,
              !timestampOverflow else { return nil }
        return MoneroMessageCodec.Receipt(
            txID: transaction.id,
            amountAtomic: amount,
            confirmations: confirmations,
            blockHeight: blockHeight,
            timestampMillis: timestampMillis
        )
    }
}
#endif
