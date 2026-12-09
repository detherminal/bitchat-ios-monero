//
// MoneroMessageCodecTests.swift
// bitchatTests
//
// This is free and unencumbered software released into the public domain.
//

import Foundation
import Testing
@testable import bitchat

struct MoneroMessageCodecTests {
    // JSON fixtures captured from Android's MoneroMessageHandler at 0e099a8
    // using a fixed clock. ChatViewModel uses the bare address form.
    private let address = "4A" + String(repeating: "A", count: 93)
    private let txID = String(repeating: "a", count: 64)
    private let timestamp: Int64 = 1_700_000_000_000

    @Test func decodesAndroidAddressShareFormats() {
        let bare = "[MONERO_ADDRESS]" + address
        let json = #"[MONERO_ADDRESS]{"address":"\#(address)","timestamp":\#(timestamp)}"#
        #expect(MoneroMessageCodec.decode(bare) == .address(address))
        #expect(MoneroMessageCodec.decode(json) == .address(address))
        #expect(MoneroMessageCodec.encode(.address(address)) == bare)
    }

    @Test func decodesAndValidatesAndroidSignedTransactionBlobs() {
        let blob = Data([0x01, 0x02, 0x03, 0x04]).base64EncodedString()
        let wire = "[XMR_TX_BLOB]" + blob
        #expect(MoneroMessageCodec.decode(wire) == .signedTransaction(blob))
        #expect(MoneroMessageCodec.encode(.signedTransaction(blob)) == wire)
        #expect(MoneroMessageCodec.decode("[XMR_TX_BLOB]not base64") == nil)
        #expect(MoneroMessageCodec.decode("[XMR_TX_BLOB]" + String(repeating: "A", count: 244)) == nil)
    }

    @Test func decodesAndroidLegacyPaymentMessagesAndPaymentJSON() throws {
        let blob = Data([0x01, 0x02, 0x03, 0x04]).base64EncodedString()
        let expected = MoneroMessageCodec.Message.payment(.init(
            amountAtomic: 125_000_000_000,
            timestampMillis: timestamp,
            status: "pending",
            txID: nil,
            destinationAddress: nil,
            signedTransaction: blob
        ))
        let legacy = #"[MONERO_PAYMENT]{"amount":"0.125","signed_tx":"\#(blob)","timestamp":\#(timestamp)}"#
        let typed = #"{"type":"monero_payment","amount":"0.125","signed_tx":"\#(blob)","timestamp":\#(timestamp)}"#
        #expect(MoneroMessageCodec.decode(legacy) == expected)
        #expect(MoneroMessageCodec.decode(typed) == expected)
        #expect(MoneroMessageCodec.encode(expected)?.hasPrefix("[MONERO_PAYMENT]") == true)

        let typedStatus = #"{"type":"monero_payment","amount":"0.125","status":"pending","timestamp":\#(timestamp)}"#
        #expect(MoneroMessageCodec.decode(typedStatus) == .payment(.init(
            amountAtomic: 125_000_000_000,
            timestampMillis: timestamp,
            status: "pending",
            txID: nil,
            destinationAddress: nil,
            signedTransaction: nil
        )))
    }

    @Test func decodesAndroidTypedMessageAliasesAndNotFoundReceipts() {
        let addressShare = #"{"type":"monero_address_share","address":"\#(address)","timestamp":\#(timestamp)}"#
        let request = #"{"type":"monero_payment_request","amount":"0.25","reason":"rent","timestamp":\#(timestamp)}"#
        let status = #"{"type":"monero_payment_status","tx_id":"\#(txID)","status":"confirmed","timestamp":\#(timestamp)}"#
        let notFound = #"[MONERO_TX_NOT_FOUND]{"tx_id":"\#(txID)"}"#

        #expect(MoneroMessageCodec.decode(addressShare) == .address(address))
        #expect(MoneroMessageCodec.decode(request) == .paymentRequest(.init(
            amountAtomic: 250_000_000_000,
            reason: "rent",
            timestampMillis: timestamp
        )))
        #expect(MoneroMessageCodec.decode(status) == .paymentStatus(.init(
            txID: txID,
            status: "confirmed",
            timestampMillis: timestamp
        )))
        #expect(MoneroMessageCodec.decode(notFound) == .transactionNotFound(txID))
    }

    @Test func exchangesAndroidPaymentRequestMessages() throws {
        let reference = #"[MONERO_REQUEST]{"amount":"0.000123456789","reason":"coffee","timestamp":1700000000000}"#
        let expected = MoneroMessageCodec.Message.paymentRequest(.init(
            amountAtomic: 123_456_789,
            reason: "coffee",
            timestampMillis: timestamp
        ))
        #expect(MoneroMessageCodec.decode(reference) == expected)
        try expectSameJSON(#require(MoneroMessageCodec.encode(expected)), reference, prefix: "[MONERO_REQUEST]")
    }

    @Test func exchangesAndroidPaymentStatusMessages() throws {
        let reference = #"[MONERO_STATUS]{"tx_id":"\#(txID)","status":"confirmed","timestamp":1700000000000}"#
        let expected = MoneroMessageCodec.Message.paymentStatus(.init(
            txID: txID,
            status: "confirmed",
            timestampMillis: timestamp
        ))
        #expect(MoneroMessageCodec.decode(reference) == expected)
        try expectSameJSON(#require(MoneroMessageCodec.encode(expected)), reference, prefix: "[MONERO_STATUS]")
    }

    @Test func exchangesAndroidTransactionAnnouncements() throws {
        let reference = announcementWire(amount: "0.000123456789")
        let expected = announcement(amount: 123_456_789)
        #expect(MoneroMessageCodec.decode(reference) == expected)
        try expectSameJSON(
            #require(MoneroMessageCodec.encode(expected)),
            reference,
            prefix: "[MONERO_TXID]"
        )
    }

    @Test func exchangesAndroidTransactionReceipts() throws {
        let reference = #"[MONERO_TX_FOUND]{"amount":"0.5","block_height":99,"tx_id":"\#(txID)","confirmations":4,"timestamp":\#(timestamp)}"#
        let expected = MoneroMessageCodec.Message.transactionFound(.init(
            txID: txID,
            amountAtomic: 500_000_000_000,
            confirmations: 4,
            blockHeight: 99,
            timestampMillis: timestamp
        ))
        #expect(MoneroMessageCodec.decode(reference) == expected)
        try expectSameJSON(
            #require(MoneroMessageCodec.encode(expected)),
            reference,
            prefix: "[MONERO_TX_FOUND]"
        )
    }

    @Test func preservesAtomicUnitsAcrossTheSignedLongRange() throws {
        let cases: [(Int64, String)] = [
            (1, "0.000000000001"),
            (1_000_000_000_000, "1"),
            (.max, "9223372.036854775807")
        ]
        for (amount, decimal) in cases {
            let receipt = MoneroMessageCodec.Message.transactionFound(.init(
                txID: txID,
                amountAtomic: amount,
                confirmations: 0,
                blockHeight: 0,
                timestampMillis: timestamp
            ))
            let encoded = try #require(MoneroMessageCodec.encode(receipt))
            #expect(encoded.contains(#""amount":"\#(decimal)""#))
            #expect(MoneroMessageCodec.decode(encoded) == receipt)
        }
    }

    @Test func omitsUnknownBlockHeightAndCanonicalizesTxID() throws {
        let expected = announcement(amount: 1)
        let encoded = try #require(MoneroMessageCodec.encode(
            announcement(amount: 1, txID: txID.uppercased(), blockHeight: 0)
        ))
        #expect(MoneroMessageCodec.decode(encoded) == expected)
        #expect(!encoded.contains("block_height"))
        #expect(MoneroMessageCodec.decode(announcementWire(amount: "1", blockHeight: 37, timestamp: 123)) ==
            announcement(amount: 1_000_000_000_000, blockHeight: 37, timestamp: 123))
    }

    @Test func enforcesThePrivatePacketLimitBeforeEncoding() throws {
        let message = announcement(amount: 1_000_000_000_000_001)
        let encoded = try #require(MoneroMessageCodec.encode(message))
        #expect(encoded.utf8.count == 255)
        let packet = try #require(PrivateMessagePacket(messageID: "test", content: encoded).encode())
        let decoded = try #require(PrivateMessagePacket.decode(from: packet))
        #expect(MoneroMessageCodec.decode(decoded.content) == message)

        let oversized = announcementWire(amount: "10000.000000000001")
        #expect(oversized.utf8.count == 256)
        #expect(MoneroMessageCodec.decode(oversized) == nil)
        #expect(MoneroMessageCodec.encode(announcement(amount: 10_000_000_000_000_001)) == nil)

        let integratedAddress = address + String(repeating: "A", count: 11)
        #expect(MoneroMessageCodec.encode(.address(integratedAddress)) != nil)
        #expect(MoneroMessageCodec.encode(announcement(amount: 1, destination: integratedAddress)) == nil)
    }

    @Test(arguments: [
        "0", "-1", "1e-12", "0,5", "0.0000000000001", "9223372.036854775808", "1.", "１"
    ])
    func rejectsInvalidWireAmounts(_ amount: String) {
        #expect(MoneroMessageCodec.decode(announcementWire(amount: amount)) == nil)
    }

    @Test func rejectsMalformedMessagesAndIgnoresOrdinaryChat() {
        for content in [
            "hello",
            "quoted [MONERO_ADDRESS]" + address,
            "[MONERO_ADDRESS]0" + address.dropFirst(),
            "[MONERO_ADDRESS]{",
            #"[MONERO_REQUEST]{"amount":"-1","reason":"","timestamp":1700000000000}"#,
            #"[MONERO_STATUS]{"tx_id":"bad","status":"confirmed","timestamp":1700000000000}"#,
            "[MONERO_TXID]{}",
            "[MONERO_TX_FOUND]{}",
            announcementWire(amount: "1", txID: String(repeating: "g", count: 64)),
            announcementWire(amount: "1", blockHeight: -1, timestamp: 123),
            announcementWire(amount: "1", timestamp: 0)
        ] {
            #expect(MoneroMessageCodec.decode(content) == nil)
        }
    }

    private func announcement(
        amount: Int64,
        txID: String? = nil,
        destination: String? = nil,
        blockHeight: Int64? = nil,
        timestamp: Int64? = nil
    ) -> MoneroMessageCodec.Message {
        .transactionID(.init(
            txID: txID ?? self.txID,
            amountAtomic: amount,
            destinationAddress: destination ?? address,
            timestampMillis: timestamp ?? self.timestamp,
            blockHeight: blockHeight
        ))
    }

    private func announcementWire(
        amount: String,
        txID: String? = nil,
        blockHeight: Int64? = nil,
        timestamp: Int64? = nil
    ) -> String {
        let height = blockHeight.map { #","block_height":\#($0)"# } ?? ""
        return #"[MONERO_TXID]{"amount":"\#(amount)","to_address":"\#(address)","tx_id":"\#(txID ?? self.txID)","timestamp":\#(timestamp ?? self.timestamp)\#(height)}"#
    }

    private func expectSameJSON(_ encoded: String, _ reference: String, prefix: String) throws {
        #expect(encoded.hasPrefix(prefix))
        let actualJSON = try JSONSerialization.jsonObject(
            with: Data(encoded.dropFirst(prefix.count).utf8)
        ) as? NSDictionary
        let expectedJSON = try JSONSerialization.jsonObject(
            with: Data(reference.dropFirst(prefix.count).utf8)
        ) as? NSDictionary
        let actual = try #require(actualJSON)
        let expected = try #require(expectedJSON)
        #expect(actual == expected)
    }
}
