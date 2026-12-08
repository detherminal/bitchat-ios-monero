import BitMonero
import Testing
@testable import bitchat

struct MoneroIncomingReceiptFactoryTests {
    @Test func createsPeerReceiptFromTheMatchedIncomingWalletRecord() {
        let txID = String(repeating: "a", count: 64)
        let snapshot = walletSnapshot(transaction: transaction(id: txID, timestamp: 1_700_000_000))

        #expect(MoneroIncomingReceiptFactory.make(transactionID: txID.uppercased(), from: snapshot) == .init(
            txID: txID,
            amountAtomic: 123_456_789_012,
            confirmations: 4,
            blockHeight: 99,
            timestampMillis: 1_700_000_000_000
        ))
    }

    @Test func rejectsReceiptValuesThatCannotFitTheWireFormat() {
        let txID = String(repeating: "b", count: 64)
        let snapshot = walletSnapshot(transaction: transaction(
            id: txID,
            amount: UInt64(Int64.max) + 1,
            timestamp: 1_700_000_000
        ))

        #expect(MoneroIncomingReceiptFactory.make(transactionID: txID, from: snapshot) == nil)
    }

    private func transaction(
        id: String,
        amount: UInt64 = 123_456_789_012,
        timestamp: Int64
    ) -> BitMonero.TransactionSnapshot {
        .init(
            id: id,
            amount: amount,
            fee: 0,
            blockHeight: 99,
            confirmations: 4,
            timestamp: timestamp,
            isIncoming: true,
            isPending: false,
            isFailed: false
        )
    }

    private func walletSnapshot(transaction: BitMonero.TransactionSnapshot) -> BitMonero.WalletSnapshot {
        .init(
            balance: 0,
            unlockedBalance: 0,
            walletHeight: 100,
            daemonHeight: 100,
            isSynchronized: true,
            transactionsTruncated: false,
            transactions: [transaction]
        )
    }
}
