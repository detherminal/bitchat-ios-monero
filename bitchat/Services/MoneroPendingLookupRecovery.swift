//
// MoneroPendingLookupRecovery.swift
// bitchat
//
// This is free and unencumbered software released into the public domain.
//

import BitFoundation
import Foundation

/// Reconstructs outstanding TxID lookups from the existing encrypted DM
/// history, avoiding a second persistent copy of transaction metadata.
enum MoneroPendingLookupRecovery {
    struct Candidate: Equatable {
        let announcement: MoneroMessageCodec.Announcement
        let peerID: PeerID
    }

    static func candidates(
        in messagesByPeerID: [String: [BitchatMessage]],
        localPeerID: PeerID
    ) -> [Candidate] {
        var completedTransactionIDs = Set<String>()
        for (rawPeerID, messages) in messagesByPeerID {
            for message in messages where message.isPrivate {
                guard let senderPeerID = message.senderPeerID,
                      senderPeerID != localPeerID else { continue }
                if case .transactionFound(let receipt) = MoneroMessageCodec.decode(message.content) {
                    completedTransactionIDs.insert("\(rawPeerID):\(receipt.txID.lowercased())")
                }
            }
        }

        var candidates: [Candidate] = []
        var seen = Set<String>()
        for rawPeerID in messagesByPeerID.keys.sorted() {
            let peerID = PeerID(str: rawPeerID)
            guard !peerID.isGroup, !peerID.isGeoDM, !peerID.isGeoChat else { continue }
            for message in messagesByPeerID[rawPeerID] ?? [] where message.isPrivate {
                guard let senderPeerID = message.senderPeerID,
                      senderPeerID != localPeerID,
                      case .transactionID(let announcement) = MoneroMessageCodec.decode(message.content) else {
                    continue
                }
                let txID = announcement.txID.lowercased()
                let key = "\(rawPeerID):\(txID)"
                guard !completedTransactionIDs.contains(key), seen.insert(key).inserted else { continue }
                candidates.append(Candidate(announcement: announcement, peerID: peerID))
            }
        }
        return candidates
    }
}
