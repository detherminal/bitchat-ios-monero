//
// MoneroMessageCodec.swift
// bitchat
//
// This is free and unencumbered software released into the public domain.
//

import Foundation

/// Android-compatible Monero wire formats. The private chat supplies the
/// authenticated sender independently of these peer-provided fields.
enum MoneroMessageCodec {
    struct Announcement: Equatable {
        let txID: String
        let amountAtomic: Int64
        let destinationAddress: String
        let timestampMillis: Int64
        let blockHeight: Int64?
    }

    struct Receipt: Equatable {
        let txID: String
        let amountAtomic: Int64
        let confirmations: Int64
        let blockHeight: Int64
        let timestampMillis: Int64
    }

    struct PaymentRequest: Equatable {
        let amountAtomic: Int64
        let reason: String
        let timestampMillis: Int64
    }

    struct PaymentStatus: Equatable {
        let txID: String
        let status: String
        let timestampMillis: Int64
    }

    struct Payment: Equatable {
        let amountAtomic: Int64
        let timestampMillis: Int64
        let status: String
        let txID: String?
        let destinationAddress: String?
        let signedTransaction: String?
    }

    enum Message: Equatable {
        case address(String)
        case payment(Payment)
        case signedTransaction(String)
        case paymentRequest(PaymentRequest)
        case paymentStatus(PaymentStatus)
        case transactionID(Announcement)
        case transactionFound(Receipt)
        case transactionNotFound(String)
    }

    private enum Prefix {
        static let address = "[MONERO_ADDRESS]"
        static let payment = "[MONERO_PAYMENT]"
        static let signedTransaction = "[XMR_TX_BLOB]"
        static let paymentRequest = "[MONERO_REQUEST]"
        static let paymentStatus = "[MONERO_STATUS]"
        static let transactionID = "[MONERO_TXID]"
        static let transactionFound = "[MONERO_TX_FOUND]"
        static let transactionNotFound = "[MONERO_TX_NOT_FOUND]"
    }

    private struct AddressBody: Decodable {
        let address: String
    }

    private struct PaymentBody: Codable {
        let amount: String
        let signedTransaction: String?
        let txID: String?
        let destinationAddress: String?
        let recipientAddress: String?
        let status: String?
        let timestampMillis: Int64

        enum CodingKeys: String, CodingKey {
            case amount, status, timestampMillis = "timestamp"
            case signedTransaction = "signed_tx"
            case txID = "tx_id"
            case destinationAddress = "to_address"
            case recipientAddress = "recipient_address"
        }
    }

    private struct TransactionNotFoundBody: Codable {
        let txID: String

        enum CodingKeys: String, CodingKey { case txID = "tx_id" }
    }

    private struct AnnouncementBody: Codable {
        let txID: String
        let amount: String
        let destinationAddress: String
        let timestampMillis: Int64
        let blockHeight: Int64?

        enum CodingKeys: String, CodingKey {
            case txID = "tx_id"
            case amount
            case destinationAddress = "to_address"
            case timestampMillis = "timestamp"
            case blockHeight = "block_height"
        }
    }

    private struct ReceiptBody: Codable {
        let txID: String
        let amount: String
        let confirmations: Int64
        let blockHeight: Int64
        let timestampMillis: Int64

        enum CodingKeys: String, CodingKey {
            case txID = "tx_id"
            case amount, confirmations
            case blockHeight = "block_height"
            case timestampMillis = "timestamp"
        }
    }

    private struct PaymentRequestBody: Codable {
        let amount: String
        let reason: String?
        let timestampMillis: Int64

        enum CodingKeys: String, CodingKey {
            case amount, reason
            case timestampMillis = "timestamp"
        }
    }

    private struct PaymentStatusBody: Codable {
        let txID: String
        let status: String
        let timestampMillis: Int64

        enum CodingKeys: String, CodingKey {
            case txID = "tx_id"
            case status, timestampMillis = "timestamp"
        }
    }

    static func encode(_ message: Message) -> String? {
        switch message {
        case .address(let address):
            guard hasAddressShape(address) else { return nil }
            return Prefix.address + address
        case .payment(let payment):
            guard let amount = formatAmount(payment.amountAtomic),
                  payment.timestampMillis > 0,
                  validStatus(payment.status),
                  let signedTransaction = payment.signedTransaction,
                  Data(base64Encoded: signedTransaction, options: []) != nil else { return nil }
            return encodeBody(PaymentBody(
                amount: amount,
                signedTransaction: signedTransaction,
                txID: payment.txID.flatMap(canonicalTxID),
                destinationAddress: payment.destinationAddress.flatMap { hasAddressShape($0) ? $0 : nil },
                recipientAddress: nil,
                status: payment.status,
                timestampMillis: payment.timestampMillis
            ), prefix: Prefix.payment)
        case .signedTransaction(let blob):
            guard Data(base64Encoded: blob, options: []) != nil else { return nil }
            let content = Prefix.signedTransaction + blob
            return PrivateMessagePacket.contentFitsOnWire(content) ? content : nil
        case .paymentRequest(let request):
            guard let amount = formatAmount(request.amountAtomic),
                  validReason(request.reason), request.timestampMillis > 0 else { return nil }
            return encodeBody(PaymentRequestBody(
                amount: amount,
                reason: request.reason,
                timestampMillis: request.timestampMillis
            ), prefix: Prefix.paymentRequest)
        case .paymentStatus(let paymentStatus):
            guard let txID = canonicalTxID(paymentStatus.txID),
                  validStatus(paymentStatus.status), paymentStatus.timestampMillis > 0 else { return nil }
            return encodeBody(PaymentStatusBody(
                txID: txID,
                status: paymentStatus.status,
                timestampMillis: paymentStatus.timestampMillis
            ), prefix: Prefix.paymentStatus)
        case .transactionID(let announcement):
            guard let txID = canonicalTxID(announcement.txID),
                  let amount = formatAmount(announcement.amountAtomic),
                  hasAddressShape(announcement.destinationAddress),
                  announcement.timestampMillis > 0,
                  (announcement.blockHeight ?? 0) >= 0 else { return nil }
            let body = AnnouncementBody(
                txID: txID,
                amount: amount,
                destinationAddress: announcement.destinationAddress,
                timestampMillis: announcement.timestampMillis,
                blockHeight: announcement.blockHeight == 0 ? nil : announcement.blockHeight
            )
            return encodeBody(body, prefix: Prefix.transactionID)
        case .transactionFound(let receipt):
            guard let txID = canonicalTxID(receipt.txID),
                  let amount = formatAmount(receipt.amountAtomic),
                  receipt.confirmations >= 0,
                  receipt.blockHeight >= 0,
                  receipt.timestampMillis > 0 else { return nil }
            let body = ReceiptBody(
                txID: txID,
                amount: amount,
                confirmations: receipt.confirmations,
                blockHeight: receipt.blockHeight,
                timestampMillis: receipt.timestampMillis
            )
            return encodeBody(body, prefix: Prefix.transactionFound)
        case .transactionNotFound(let txID):
            guard let txID = canonicalTxID(txID) else { return nil }
            return encodeBody(TransactionNotFoundBody(txID: txID), prefix: Prefix.transactionNotFound)
        }
    }

    static func decode(_ content: String) -> Message? {
        guard PrivateMessagePacket.contentFitsOnWire(content) else { return nil }
        let decoder = JSONDecoder()

        if content.hasPrefix(Prefix.signedTransaction) {
            let blob = String(content.dropFirst(Prefix.signedTransaction.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !blob.isEmpty, Data(base64Encoded: blob, options: []) != nil else { return nil }
            return .signedTransaction(blob)
        }

        if content.hasPrefix(Prefix.payment) {
            return decodePayment(Data(content.dropFirst(Prefix.payment.count).utf8))
        }

        if content.hasPrefix(Prefix.transactionNotFound) {
            let payload = Data(content.dropFirst(Prefix.transactionNotFound.count).utf8)
            guard let body = try? decoder.decode(TransactionNotFoundBody.self, from: payload),
                  let txID = canonicalTxID(body.txID) else { return nil }
            return .transactionNotFound(txID)
        }

        if content.hasPrefix(Prefix.address) {
            let suffix = content.dropFirst(Prefix.address.count)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Android's private-chat action sends a bare address. Its message
            // builder also defines a prefixed JSON form.
            let body = try? decoder.decode(AddressBody.self, from: Data(suffix.utf8))
            let address = body?.address ?? suffix
            return hasAddressShape(address) ? .address(address) : nil
        }
        if content.hasPrefix(Prefix.paymentRequest) {
            let payload = Data(content.dropFirst(Prefix.paymentRequest.count).utf8)
            guard let body = try? decoder.decode(PaymentRequestBody.self, from: payload),
                  let amount = parseAmount(body.amount), validReason(body.reason ?? ""),
                  body.timestampMillis > 0 else { return nil }
            return .paymentRequest(PaymentRequest(
                amountAtomic: amount,
                reason: body.reason ?? "",
                timestampMillis: body.timestampMillis
            ))
        }
        if content.hasPrefix(Prefix.paymentStatus) {
            let payload = Data(content.dropFirst(Prefix.paymentStatus.count).utf8)
            guard let body = try? decoder.decode(PaymentStatusBody.self, from: payload),
                  let txID = canonicalTxID(body.txID), validStatus(body.status),
                  body.timestampMillis > 0 else { return nil }
            return .paymentStatus(PaymentStatus(
                txID: txID,
                status: body.status,
                timestampMillis: body.timestampMillis
            ))
        }
        if content.hasPrefix(Prefix.transactionID) {
            let payload = Data(content.dropFirst(Prefix.transactionID.count).utf8)
            guard let body = try? decoder.decode(AnnouncementBody.self, from: payload),
                  let txID = canonicalTxID(body.txID),
                  let amount = parseAmount(body.amount),
                  hasAddressShape(body.destinationAddress),
                  body.timestampMillis > 0,
                  (body.blockHeight ?? 0) >= 0 else { return nil }
            return .transactionID(Announcement(
                txID: txID,
                amountAtomic: amount,
                destinationAddress: body.destinationAddress,
                timestampMillis: body.timestampMillis,
                blockHeight: body.blockHeight == 0 ? nil : body.blockHeight
            ))
        }
        if content.hasPrefix(Prefix.transactionFound) {
            let payload = Data(content.dropFirst(Prefix.transactionFound.count).utf8)
            guard let body = try? decoder.decode(ReceiptBody.self, from: payload),
                  let txID = canonicalTxID(body.txID),
                  let amount = parseAmount(body.amount),
                  body.confirmations >= 0,
                  body.blockHeight >= 0,
                  body.timestampMillis > 0 else { return nil }
            return .transactionFound(Receipt(
                txID: txID,
                amountAtomic: amount,
                confirmations: body.confirmations,
                blockHeight: body.blockHeight,
                timestampMillis: body.timestampMillis
            ))
        }
        guard let data = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "monero_payment":
            return decodePayment(data)
        case "monero_address_share":
            guard let address = object["address"] as? String, hasAddressShape(address) else { return nil }
            return .address(address)
        case "monero_payment_request":
            return decodePaymentRequest(data)
        case "monero_payment_status":
            return decodePaymentStatus(data)
        default:
            return nil
        }
    }

    private static func decodePayment(_ data: Data) -> Message? {
        guard let body = try? JSONDecoder().decode(PaymentBody.self, from: data),
              let amount = parseAmount(body.amount), amount > 0,
              body.timestampMillis > 0 else { return nil }
        let signedTransaction = body.signedTransaction?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let signedTransaction {
            guard !signedTransaction.isEmpty,
                  Data(base64Encoded: signedTransaction, options: []) != nil else { return nil }
        }
        let txID = body.txID.flatMap(canonicalTxID)
        let destination = (body.destinationAddress ?? body.recipientAddress).flatMap {
            hasAddressShape($0) ? $0 : nil
        }
        if signedTransaction == nil, let txID, let destination {
            return .transactionID(Announcement(
                txID: txID,
                amountAtomic: amount,
                destinationAddress: destination,
                timestampMillis: body.timestampMillis,
                blockHeight: nil
            ))
        }
        return .payment(Payment(
            amountAtomic: amount,
            timestampMillis: body.timestampMillis,
            status: body.status.flatMap { validStatus($0) ? $0 : nil } ?? "pending",
            txID: txID,
            destinationAddress: destination,
            signedTransaction: signedTransaction
        ))
    }

    private static func decodePaymentRequest(_ data: Data) -> Message? {
        guard let body = try? JSONDecoder().decode(PaymentRequestBody.self, from: data),
              let amount = parseAmount(body.amount), validReason(body.reason ?? ""),
              body.timestampMillis > 0 else { return nil }
        return .paymentRequest(PaymentRequest(
            amountAtomic: amount,
            reason: body.reason ?? "",
            timestampMillis: body.timestampMillis
        ))
    }

    private static func decodePaymentStatus(_ data: Data) -> Message? {
        guard let body = try? JSONDecoder().decode(PaymentStatusBody.self, from: data),
              let txID = canonicalTxID(body.txID), validStatus(body.status),
              body.timestampMillis > 0 else { return nil }
        return .paymentStatus(PaymentStatus(
            txID: txID,
            status: body.status,
            timestampMillis: body.timestampMillis
        ))
    }

    private static func encodeBody(_ body: some Encodable, prefix: String) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(body) else { return nil }
        let content = prefix + String(decoding: data, as: UTF8.self)
        return PrivateMessagePacket.contentFitsOnWire(content) ? content : nil
    }

    private static func canonicalTxID(_ text: String) -> String? {
        guard text.utf8.count == 64, text.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        return text.lowercased()
    }

    /// The wallet will validate the checksum and network before using the address.
    private static func hasAddressShape(_ text: String) -> Bool {
        let bytes = text.utf8
        guard bytes.count == 95 || bytes.count == 106 else { return false }
        let alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".utf8
        return bytes.allSatisfy { alphabet.contains($0) }
    }

    private static let atomicDigits = 12
    private static let atomicUnitsPerXMR: Int64 = 1_000_000_000_000

    /// Wire amounts use a decimal point and Android stores atomic units in a signed Long.
    private static func parseAmount(_ text: String) -> Int64? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let whole = parts.first, !whole.isEmpty else { return nil }
        let fraction = parts.count == 2 ? parts[1] : ""
        guard (parts.count == 1 || !fraction.isEmpty),
              fraction.utf8.count <= atomicDigits,
              whole.utf8.allSatisfy({ (48...57).contains($0) }),
              fraction.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let padded = whole + fraction + String(repeating: "0", count: atomicDigits - fraction.utf8.count)
        guard let amount = Int64(padded), amount > 0 else { return nil }
        return amount
    }

    private static func formatAmount(_ amount: Int64) -> String? {
        guard amount > 0 else { return nil }
        let whole = amount / atomicUnitsPerXMR
        let remainder = amount % atomicUnitsPerXMR
        guard remainder > 0 else { return String(whole) }
        var fraction = String(remainder)
        fraction = String(repeating: "0", count: atomicDigits - fraction.count) + fraction
        while fraction.last == "0" {
            fraction.removeLast()
        }
        return "\(whole).\(fraction)"
    }

    private static func validReason(_ value: String) -> Bool {
        value.utf8.count <= 96 && !value.utf8.contains(0)
    }

    private static func validStatus(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 96 && !value.utf8.contains(0)
    }
}
