#if os(iOS)
import BitMonero
import SwiftUI
import UIKit

struct MoneroWalletSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @ThemedPalette private var palette
    @AppStorage("monero.daemon.address") private var daemonAddress = ""

    @State private var walletInfo: BitMonero.WalletInfo?
    @State private var selectedNetwork = WalletNetwork.mainnet
    @State private var showingRestore = false
    @State private var recoveryPhrase: String?
    @State private var walletSnapshot: BitMonero.WalletSnapshot?
    @State private var restoreSeed = ""
    @State private var restoreHeight = "0"
    @State private var errorMessage: String?
    @State private var isBusy = false

    private enum WalletNetwork: String, CaseIterable, Identifiable {
        case mainnet
        case testnet
        case stagenet

        var id: String { rawValue }

        var nativeValue: BitMonero.Network {
            switch self {
            case .mainnet: .mainnet
            case .testnet: .testnet
            case .stagenet: .stagenet
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ThemedSheetHeader(
                title: String(localized: "monero.wallet.title", defaultValue: "Monero Wallet"),
                subtitle: String(localized: "monero.wallet.subtitle", defaultValue: "Manage your Monero wallet on this device."),
                onClose: { dismiss() }
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let walletInfo {
                        walletCard(walletInfo)
                        syncCard
                        if let walletSnapshot {
                            transactionHistoryCard(walletSnapshot)
                        }
                    } else if showingRestore {
                        restoreCard
                    } else {
                        setupCard
                    }

                    if let recoveryPhrase {
                        recoveryCard(recoveryPhrase)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("monero.wallet.error")
                    }
                }
                .padding(16)
            }
        }
        .themedSheetBackground()
        .foregroundColor(palette.primary)
        .task { await loadExistingWallet() }
    }

    private var setupCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(String(localized: "monero.wallet.network", defaultValue: "Network"))
                .font(.headline)
            Picker(String(localized: "monero.wallet.network", defaultValue: "Network"), selection: $selectedNetwork) {
                Text("Mainnet").tag(WalletNetwork.mainnet)
                Text("Testnet").tag(WalletNetwork.testnet)
                Text("Stagenet").tag(WalletNetwork.stagenet)
            }
            .pickerStyle(.segmented)

            Button {
                Task { await createWallet() }
            } label: {
                Label(String(localized: "monero.wallet.create", defaultValue: "Create wallet"), systemImage: "plus.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isBusy)

            Button(String(localized: "monero.wallet.restore", defaultValue: "Restore from recovery phrase")) {
                showingRestore = true
            }
            .frame(maxWidth: .infinity)
            .buttonStyle(.bordered)
            .disabled(isBusy)
        }
        .padding(16)
        .background(palette.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private var restoreCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "monero.wallet.restore.title", defaultValue: "Restore wallet"))
                .font(.headline)
            TextEditor(text: $restoreSeed)
                .frame(minHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(palette.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(String(localized: "monero.wallet.restore.phrase", defaultValue: "Recovery phrase"))
            TextField(String(localized: "monero.wallet.restore.height", defaultValue: "Restore height (0 to scan from the start)"), text: $restoreHeight)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button(String(localized: "common.cancel", defaultValue: "Cancel")) { showingRestore = false }
                    .buttonStyle(.bordered)
                Button(String(localized: "monero.wallet.restore.action", defaultValue: "Restore")) {
                    Task { await restoreWallet() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy || restoreSeed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .background(palette.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private func walletCard(_ info: BitMonero.WalletInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(String(localized: "monero.wallet.ready", defaultValue: "Wallet ready"), systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Spacer()
                Text(networkName(info.network))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondary)
            }
            Text(info.address)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityIdentifier("monero.wallet.address")
            Button {
                UIPasteboard.general.string = info.address
            } label: {
                Label(String(localized: "monero.wallet.copyAddress", defaultValue: "Copy address"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)

            Button {
                Task { await revealRecoveryPhrase() }
            } label: {
                Label(String(localized: "monero.wallet.showRecovery", defaultValue: "Show recovery phrase"), systemImage: "key.horizontal")
            }
            .buttonStyle(.bordered)
            .disabled(isBusy || recoveryPhrase != nil)
        }
        .padding(16)
        .background(palette.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private func recoveryCard(_ phrase: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(String(localized: "monero.wallet.backup.title", defaultValue: "Recovery phrase"), systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(String(localized: "monero.wallet.backup.warning", defaultValue: "Anyone with these words can spend your Monero. Write them down and keep them private."))
                .font(.footnote)
            Text(phrase)
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .accessibilityIdentifier("monero.wallet.recoveryPhrase")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "monero.sync.title", defaultValue: "Wallet sync"), systemImage: "arrow.triangle.2.circlepath")
                .font(.headline)
            TextField(
                String(localized: "monero.sync.daemon", defaultValue: "HTTPS daemon URL"),
                text: $daemonAddress
            )
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .textFieldStyle(.roundedBorder)
            Text(String(localized: "monero.sync.privacy", defaultValue: "Use an HTTPS daemon. Sync follows Bitchat’s network and Tor settings."))
                .font(.footnote)
                .foregroundStyle(palette.secondary)
            Button {
                Task { await synchronizeWallet() }
            } label: {
                if isBusy {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Label(String(localized: "monero.sync.action", defaultValue: "Sync wallet"), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isBusy || daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let walletSnapshot {
                Divider()
                balanceRow(String(localized: "monero.balance.total", defaultValue: "Balance"), amount: walletSnapshot.balance)
                balanceRow(String(localized: "monero.balance.unlocked", defaultValue: "Unlocked"), amount: walletSnapshot.unlockedBalance)
                Text(String(
                    format: String(localized: "monero.sync.height", defaultValue: "Wallet height: %llu / daemon height: %llu"),
                    walletSnapshot.walletHeight,
                    walletSnapshot.daemonHeight
                ))
                .font(.caption)
                .foregroundStyle(palette.secondary)
            }
        }
        .padding(16)
        .background(palette.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private func balanceRow(_ title: String, amount: UInt64) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(formattedXMR(amount)) XMR")
                .font(.system(.body, design: .monospaced).weight(.semibold))
                .accessibilityIdentifier(title == String(localized: "monero.balance.total", defaultValue: "Balance") ? "monero.wallet.balance" : "monero.wallet.unlockedBalance")
        }
    }

    private func transactionHistoryCard(_ snapshot: BitMonero.WalletSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(String(localized: "monero.history.title", defaultValue: "Transactions"), systemImage: "list.bullet.rectangle")
                .font(.headline)

            if snapshot.transactions.isEmpty {
                Text(String(localized: "monero.history.empty", defaultValue: "No transactions found."))
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
            } else {
                ForEach(Array(snapshot.transactions.enumerated()), id: \.element.id) { index, transaction in
                    transactionRow(transaction)
                    if index < snapshot.transactions.count - 1 {
                        Divider()
                    }
                }
            }

            if snapshot.transactionsTruncated {
                Text(String(localized: "monero.history.truncated", defaultValue: "Showing the most recent 100 transactions."))
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
            }
        }
        .padding(16)
        .background(palette.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private func transactionRow(_ transaction: BitMonero.TransactionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label(
                    transaction.isIncoming
                        ? String(localized: "monero.history.received", defaultValue: "Received")
                        : String(localized: "monero.history.sent", defaultValue: "Sent"),
                    systemImage: transaction.isIncoming ? "arrow.down.left" : "arrow.up.right"
                )
                .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(transaction.isIncoming ? "+" : "−")\(formattedXMR(transaction.amount)) XMR")
                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
            }

            HStack {
                Text(transactionStatus(transaction))
                Spacer()
                Text(Date(timeIntervalSince1970: TimeInterval(transaction.timestamp)).formatted(date: .abbreviated, time: .shortened))
            }
            .font(.caption)
            .foregroundStyle(palette.secondary)

            Button {
                UIPasteboard.general.string = transaction.id
            } label: {
                Label {
                    Text(transaction.id)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } icon: {
                    Image(systemName: "doc.on.doc")
                }
                .font(.system(.caption2, design: .monospaced))
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.secondary)
            .accessibilityLabel(String(localized: "monero.history.copyTxID", defaultValue: "Copy transaction ID"))

            if !transaction.isIncoming, transaction.fee > 0 {
                Text(String(
                    format: String(localized: "monero.history.fee", defaultValue: "Fee: %@ XMR"),
                    formattedXMR(transaction.fee)
                ))
                .font(.caption2)
                .foregroundStyle(palette.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private func transactionStatus(_ transaction: BitMonero.TransactionSnapshot) -> String {
        if transaction.isFailed {
            return String(localized: "monero.history.failed", defaultValue: "Failed")
        }
        if transaction.isPending {
            return String(localized: "monero.history.pending", defaultValue: "Pending")
        }
        return String(
            format: String(localized: "monero.history.confirmations", defaultValue: "%llu confirmations"),
            transaction.confirmations
        )
    }

    private func loadExistingWallet() async {
        guard !isBusy, walletInfo == nil else { return }
        do {
            walletInfo = try await MoneroWalletService.open()
        } catch BitMonero.WalletError.walletNotFound {
            // A new wallet can be created or restored from the setup screen.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createWallet() async {
        await performWalletOperation {
            walletInfo = try await MoneroWalletService.create(network: selectedNetwork.nativeValue)
            recoveryPhrase = try await MoneroWalletService.recoveryPhrase()
        }
    }

    private func restoreWallet() async {
        guard let height = UInt64(restoreHeight) else {
            errorMessage = String(localized: "monero.wallet.restore.invalidHeight", defaultValue: "Enter a valid restore height.")
            return
        }
        await performWalletOperation {
            walletInfo = try await MoneroWalletService.restore(
                seed: restoreSeed,
                network: selectedNetwork.nativeValue,
                restoreHeight: height
            )
            showingRestore = false
            restoreSeed = ""
        }
    }

    private func revealRecoveryPhrase() async {
        await performWalletOperation { recoveryPhrase = try await MoneroWalletService.recoveryPhrase() }
    }

    private func synchronizeWallet() async {
        await performWalletOperation {
            walletSnapshot = try await MoneroWalletService.synchronize(
                daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    private func formattedXMR(_ atomicUnits: UInt64) -> String {
        let amount = NSDecimalNumber(mantissa: atomicUnits, exponent: -12, isNegative: false)
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 12
        return formatter.string(from: amount) ?? amount.stringValue
    }

    private func performWalletOperation(_ operation: () async throws -> Void) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            try await operation()
        } catch {
            errorMessage = String(describing: error)
        }
    }

    private func networkName(_ network: BitMonero.Network) -> String {
        switch network {
        case .mainnet: "Mainnet"
        case .testnet: "Testnet"
        case .stagenet: "Stagenet"
        }
    }
}
#endif
