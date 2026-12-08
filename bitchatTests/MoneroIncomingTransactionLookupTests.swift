import BitMonero
import Testing

struct MoneroIncomingTransactionLookupTests {
    @Test func findsOnlyTheMatchingIncomingTransaction() {
        let txID = String(repeating: "a", count: 64)
        let matchingIncoming = transaction(id: txID, incoming: true)
        let snapshot = walletSnapshot(transactions: [
            transaction(id: String(repeating: "b", count: 64), incoming: true),
            transaction(id: txID, incoming: false),
            matchingIncoming
        ])

        #expect(snapshot.incomingTransaction(matching: txID.uppercased()) == matchingIncoming)
    }

    @Test func ignoresFailedAndDoesNotMatchMissingTransactions() {
        let failedID = String(repeating: "c", count: 64)
        let snapshot = walletSnapshot(transactions: [transaction(id: failedID, incoming: true, failed: true)])

        #expect(snapshot.incomingTransaction(matching: failedID) == nil)
        #expect(snapshot.incomingTransaction(matching: String(repeating: "d", count: 64)) == nil)
    }

    private func transaction(id: String, incoming: Bool, failed: Bool = false) -> BitMonero.TransactionSnapshot {
        .init(
            id: id,
            amount: 123_456_789_012,
            fee: 0,
            blockHeight: 99,
            confirmations: 4,
            timestamp: 1_700_000_000,
            isIncoming: incoming,
            isPending: false,
            isFailed: failed
        )
    }

    private func walletSnapshot(transactions: [BitMonero.TransactionSnapshot]) -> BitMonero.WalletSnapshot {
        .init(
            balance: 0,
            unlockedBalance: 0,
            walletHeight: 100,
            daemonHeight: 100,
            isSynchronized: true,
            transactionsTruncated: false,
            transactions: transactions
        )
    }
}
