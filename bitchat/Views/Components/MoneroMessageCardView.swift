//
// MoneroMessageCardView.swift
// bitchat
//
// This is free and unencumbered software released into the public domain.
//

import SwiftUI

struct MoneroMessageCardView: View {
    @ThemedPalette private var palette

    let message: MoneroMessageCodec.Message
    var onImportSignedTransaction: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "bitcoinsign.circle.fill")
                    .foregroundStyle(palette.accentBlue)
                Text(title)
                    .bitchatFont(size: 13, weight: .semibold)
                    .foregroundStyle(palette.primary)
                Spacer(minLength: 8)
                if case .transactionFound = message {
                    Text("Peer reported")
                        .bitchatFont(size: 10, weight: .medium)
                        .foregroundStyle(palette.secondary)
                }
            }

            switch message {
            case .address(let address):
                valueRow(label: "Address", value: Self.abbreviated(address), copyValue: address)
            case .signedTransaction(let blob):
                Text("The sender shared a signed transaction. Review before broadcasting it.")
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                Button {
                    ClipboardHelper.copy(blob)
                } label: {
                    Label("Copy signed transaction", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                if let onImportSignedTransaction {
                    Button {
                        onImportSignedTransaction(blob)
                    } label: {
                        Label("Review and broadcast…", systemImage: "paperplane")
                    }
                    .buttonStyle(.borderedProminent)
                }
            case .paymentRequest(let request):
                valueRow(label: "Requested", value: Self.formattedAmount(request.amountAtomic) + " XMR")
                if !request.reason.isEmpty {
                    valueRow(label: "Reason", value: request.reason)
                }
            case .paymentStatus(let paymentStatus):
                valueRow(label: "Status", value: paymentStatus.status)
                valueRow(label: "Transaction ID", value: Self.abbreviated(paymentStatus.txID), copyValue: paymentStatus.txID)
            case .transactionID(let announcement):
                valueRow(label: "Amount", value: Self.formattedAmount(announcement.amountAtomic) + " XMR")
                valueRow(label: "To", value: Self.abbreviated(announcement.destinationAddress), copyValue: announcement.destinationAddress)
                valueRow(label: "Transaction ID", value: Self.abbreviated(announcement.txID), copyValue: announcement.txID)
            case .transactionFound(let receipt):
                valueRow(label: "Amount", value: Self.formattedAmount(receipt.amountAtomic) + " XMR")
                valueRow(label: "Confirmations", value: String(receipt.confirmations))
                valueRow(label: "Block", value: String(receipt.blockHeight))
                valueRow(label: "Transaction ID", value: Self.abbreviated(receipt.txID), copyValue: receipt.txID)
            }
        }
        .padding(12)
        .frame(maxWidth: 340, alignment: .leading)
        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(palette.cardBorder, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        switch message {
        case .address: "Monero address"
        case .signedTransaction: "Signed Monero transaction"
        case .paymentRequest: "Monero payment request"
        case .paymentStatus: "Monero payment status"
        case .transactionID: "Monero transfer"
        case .transactionFound: "Monero transaction found"
        }
    }

    @ViewBuilder
    private func valueRow(label: String, value: String, copyValue: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .bitchatFont(size: 11, weight: .medium)
                .foregroundStyle(palette.secondary)
            Spacer(minLength: 4)
            Text(verbatim: value)
                .bitchatFont(size: 11, weight: .medium)
                .foregroundStyle(palette.primary)
                .lineLimit(1)
                .textSelection(.enabled)
            if let copyValue {
                Button {
                    ClipboardHelper.copy(copyValue)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(palette.accentBlue)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy \(label)")
            }
        }
    }

    nonisolated static func formattedAmount(_ amountAtomic: Int64) -> String {
        let units: Int64 = 1_000_000_000_000
        let whole = amountAtomic / units
        let remainder = amountAtomic % units
        guard remainder > 0 else { return String(whole) }
        var fraction = String(remainder)
        fraction = String(repeating: "0", count: 12 - fraction.count) + fraction
        while fraction.last == "0" { fraction.removeLast() }
        return "\(whole).\(fraction)"
    }

    private static func abbreviated(_ value: String) -> String {
        guard value.count > 24 else { return value }
        return "\(value.prefix(12))…\(value.suffix(8))"
    }
}
