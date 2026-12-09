#if os(iOS)
import BitMonero
import SwiftUI
import UIKit

struct MoneroWalletSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @ThemedPalette private var palette
    @ObservedObject private var automaticSync = MoneroForegroundSyncCoordinator.shared
    @AppStorage("monero.daemon.address") private var daemonAddress = ""

    @State private var walletInfo: BitMonero.WalletInfo?
    @State private var selectedNetwork = WalletNetwork.mainnet
    @State private var showingRestore = false
    @State private var showReplaceConfirmation = false
    @State private var showDeleteConfirmation = false
    @State private var showRescanConfirmation = false
    @State private var showAddressQRCode = false
    @State private var showSignedTransactionConfirmation = false
    @State private var recoveryPhrase: String?
    @State private var walletSnapshot: BitMonero.WalletSnapshot?
    @State private var selectedTransaction: BitMonero.TransactionSnapshot?
    @State private var transferQuote: BitMonero.TransferQuote?
    @State private var reviewedDestination: String?
    @State private var reviewedAmount: UInt64?
    @State private var showTransferConfirmation = false
    @State private var transferStatus: String?
    @State private var restoreSeed = ""
    @State private var restoreHeight = "0"
    @State private var destinationInput = ""
    @State private var amountInput = ""
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var isSyncing = false
    @State private var syncProgress: BitMonero.WalletSyncProgress?
    @State private var signedTransactionInput = ""

    var onTransferSent: ((BitMonero.TransferReceipt, String, UInt64) -> Void)?
    var onPreparedTransaction: ((BitMonero.PreparedTransaction) -> Void)?

    init(
        initialDestinationAddress: String? = nil,
        onTransferSent: ((BitMonero.TransferReceipt, String, UInt64) -> Void)? = nil,
        initialSignedTransaction: String? = nil,
        onPreparedTransaction: ((BitMonero.PreparedTransaction) -> Void)? = nil
    ) {
        _destinationInput = State(initialValue: initialDestinationAddress ?? "")
        _signedTransactionInput = State(initialValue: initialSignedTransaction ?? "")
        self.onTransferSent = onTransferSent
        self.onPreparedTransaction = onPreparedTransaction
    }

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

            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if showingRestore {
                            restoreCard
                        } else if let walletInfo {
                            walletCard(walletInfo)
                            syncCard
                            sendCard
                            importSignedTransactionCard
                            if let walletSnapshot {
                                transactionHistoryCard(walletSnapshot)
                                    .id("monero-transaction-history")
                            }
                        } else if isBusy {
                            Label(String(localized: "monero.wallet.open.progress", defaultValue: "Opening wallet…"), systemImage: "lock.fill")
                                .frame(maxWidth: .infinity, alignment: .leading)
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
                .onChange(of: walletSnapshot) { _, snapshot in
                    #if DEBUG
                    if snapshot != nil,
                       ProcessInfo.processInfo.arguments.contains("--show-monero-transactions") {
                        withAnimation { scrollProxy.scrollTo("monero-transaction-history", anchor: .bottom) }
                    }
                    #endif
                }
            }
        }
        .themedSheetBackground()
        .foregroundColor(palette.primary)
        .onChange(of: automaticSync.walletInfo) { _, info in
            guard info == walletInfo, let snapshot = automaticSync.snapshot else { return }
            walletSnapshot = snapshot
        }
        .onChange(of: automaticSync.snapshot) { _, snapshot in
            guard automaticSync.walletInfo == walletInfo, let snapshot else { return }
            walletSnapshot = snapshot
        }
        .onChange(of: automaticSync.progress) { _, progress in
            guard automaticSync.walletInfo == walletInfo, automaticSync.isSyncing else { return }
            syncProgress = progress
        }
        .onChange(of: automaticSync.isSyncing) { _, syncing in
            if !isBusy { isSyncing = syncing }
        }
        .onChange(of: automaticSync.lastError) { _, error in
            if !isBusy, let error { errorMessage = error }
        }
        .task {
            await loadExistingWallet()
            if walletInfo != nil,
               !daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await synchronizeWallet()
            }
            #if DEBUG
            if let restoreArgument = ProcessInfo.processInfo.arguments.first(where: {
                $0.hasPrefix("--rescan-monero-from=")
            }), let birthdayHeight = UInt64(restoreArgument.split(separator: "=", maxSplits: 1).last ?? ""),
               walletInfo != nil,
               !daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let scanStartHeight = birthdayHeight > 100 ? birthdayHeight - 100 : 0
                await performWalletOperation {
                    walletSnapshot = nil
                    let daemon = daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                    isSyncing = true
                    defer { isSyncing = false }
                    syncProgress = nil
                    try await MoneroWalletService.rescan(
                        restoreHeight: scanStartHeight,
                        daemonAddress: daemon,
                        progress: syncProgressReporter
                    )
                    walletSnapshot = try await synchronizeWalletSnapshot(daemonAddress: daemon)
                }
            }
            #endif
        }
        .sheet(item: $selectedTransaction) { transaction in
            transactionDetailsSheet(transaction)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            String(localized: "monero.send.confirm.title", defaultValue: "Review Monero transfer"),
            isPresented: $showTransferConfirmation,
            titleVisibility: .visible
        ) {
            if onPreparedTransaction != nil {
                Button(String(localized: "monero.send.prepareForChat", defaultValue: "Prepare signed transaction for chat")) {
                    Task { await prepareTransactionForChat() }
                }
            }
            Button(String(localized: "monero.send.confirm.action", defaultValue: "Send XMR"), role: .destructive) {
                Task { await sendTransfer() }
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {
                transferQuote = nil
                reviewedDestination = nil
                reviewedAmount = nil
            }
        } message: {
            if let transferQuote, let reviewedDestination {
                Text(String(
                    format: String(localized: "monero.send.confirm.message", defaultValue: "Send %@ XMR to %@? Maximum network fee: %@ XMR."),
                    formattedXMR(transferQuote.amount),
                    reviewedDestination,
                    formattedXMR(transferQuote.fee)
                ))
            }
        }
        .confirmationDialog(
            String(localized: "monero.wallet.replace.confirm.title", defaultValue: "Replace this wallet?"),
            isPresented: $showReplaceConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "monero.wallet.replace.confirm.action", defaultValue: "Replace wallet"), role: .destructive) {
                Task { await replaceWallet() }
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "monero.wallet.replace.confirm.message", defaultValue: "The new recovery phrase will replace the wallet currently stored on this device. Make sure you have backed up its recovery phrase."))
        }
        .confirmationDialog(
            String(localized: "monero.wallet.delete.confirm.title", defaultValue: "Delete this wallet?"),
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "monero.wallet.delete.confirm.action", defaultValue: "Delete wallet"), role: .destructive) {
                Task { await deleteWallet() }
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "monero.wallet.delete.confirm.message", defaultValue: "This removes the wallet and its local password from this device. You will need the recovery phrase to restore it later."))
        }
        .confirmationDialog(
            String(localized: "monero.rescan.confirm.title", defaultValue: "Rescan wallet?"),
            isPresented: $showRescanConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "monero.rescan.confirm.action", defaultValue: "Rescan wallet"), role: .destructive) {
                Task { await rescanWallet() }
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "monero.rescan.confirm.message", defaultValue: "This scans the configured HTTPS daemon again from the wallet’s restore height. It can take a long time; existing history will be rebuilt during the scan."))
        }
        .confirmationDialog(
            String(localized: "monero.import.confirm.title", defaultValue: "Broadcast signed transaction?"),
            isPresented: $showSignedTransactionConfirmation,
            titleVisibility: .visible
        ) {
            Button(String(localized: "monero.import.confirm.action", defaultValue: "Broadcast transaction"), role: .destructive) {
                Task { await submitSignedTransaction() }
            }
            Button(String(localized: "common.cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "monero.import.confirm.message", defaultValue: "This will broadcast the signed transaction received in chat. Confirm its details with the sender before continuing."))
        }
    }

    private var setupCard: some View {
        ThemedCard {
            VStack(alignment: .leading, spacing: 12) {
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
        }
    }

    private var restoreCard: some View {
        ThemedCard {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(localized: "monero.wallet.restore.title", defaultValue: "Restore wallet"))
                    .font(.headline)
                Picker(String(localized: "monero.wallet.network", defaultValue: "Network"), selection: $selectedNetwork) {
                    Text("Mainnet").tag(WalletNetwork.mainnet)
                    Text("Testnet").tag(WalletNetwork.testnet)
                    Text("Stagenet").tag(WalletNetwork.stagenet)
                }
                .pickerStyle(.segmented)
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
                        .disabled(isBusy)
                    Button {
                        Task { await restoreWallet() }
                    } label: {
                        if isBusy {
                            Label {
                                Text(String(localized: "monero.wallet.restore.progress", defaultValue: "Restoring wallet…"))
                            } icon: {
                                ProgressView()
                            }
                        } else {
                            Text(String(localized: "monero.wallet.restore.action", defaultValue: "Restore"))
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || restoreSeed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func walletCard(_ info: BitMonero.WalletInfo) -> some View {
        ThemedCard(padding: 16, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Label(String(localized: "monero.wallet.ready", defaultValue: "Monero wallet"), systemImage: "circle.hexagongrid.fill")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Text(networkName(info.network))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondary)
                }

                if let walletSnapshot {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(localized: "monero.balance.unlocked", defaultValue: "Unlocked balance"))
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                        Text("\(formattedXMR(walletSnapshot.unlockedBalance)) XMR")
                            .font(.system(.title2, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .accessibilityIdentifier("monero.wallet.unlockedBalance")
                    }

                    HStack(spacing: 8) {
                        Text(String(localized: "monero.balance.totalLabel", defaultValue: "Total balance"))
                            .foregroundStyle(palette.secondary)
                        Text("\(formattedXMR(walletSnapshot.balance)) XMR")
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .accessibilityIdentifier("monero.wallet.balance")
                    }
                    .font(.caption)
                } else {
                    Text(String(
                        localized: isSyncing ? "monero.balance.loading" : "monero.balance.syncRequired",
                        defaultValue: isSyncing ? "Loading wallet balance…" : "Sync to load balance"
                    ))
                        .font(.subheadline)
                        .foregroundStyle(palette.secondary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(String(localized: "monero.wallet.address.label", defaultValue: "Wallet address"))
                        .font(.caption)
                        .foregroundStyle(palette.secondary)
                    Text(info.address)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .accessibilityIdentifier("monero.wallet.address")
                }

                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = info.address
                    } label: {
                        Label(String(localized: "monero.wallet.copyAddress", defaultValue: "Copy address"), systemImage: "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy)

                    Menu {
                        Button {
                            showAddressQRCode.toggle()
                        } label: {
                            Label(
                                String(localized: showAddressQRCode ? "monero.wallet.hideQR" : "monero.wallet.showQR", defaultValue: showAddressQRCode ? "Hide address QR code" : "Show address QR code"),
                                systemImage: "qrcode"
                            )
                        }

                        Button {
                            Task { await revealRecoveryPhrase() }
                        } label: {
                            Label(String(localized: "monero.wallet.showRecovery", defaultValue: "Show recovery phrase"), systemImage: "key.horizontal")
                        }
                        .disabled(isBusy || recoveryPhrase != nil)

                        Button {
                            showingRestore = true
                            restoreSeed = ""
                            restoreHeight = "0"
                            selectedNetwork = WalletNetwork(rawValue: networkRawValue(info.network)) ?? .mainnet
                        } label: {
                            Label(String(localized: "monero.wallet.replace", defaultValue: "Restore another wallet"), systemImage: "arrow.2.squarepath")
                        }
                        .disabled(isBusy)

                        Button(role: .destructive) {
                            showDeleteConfirmation = true
                        } label: {
                            Label(String(localized: "monero.wallet.delete", defaultValue: "Delete wallet"), systemImage: "trash")
                        }
                        .disabled(isBusy)
                    } label: {
                        Label(String(localized: "monero.wallet.more", defaultValue: "More"), systemImage: "ellipsis")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(String(localized: "monero.wallet.more", defaultValue: "Wallet options"))
                }

                if showAddressQRCode {
                    VStack(spacing: 8) {
                        QRCodeImage(data: info.address, size: 184)
                            .padding(12)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityLabel(String(localized: "monero.wallet.addressQR", defaultValue: "QR code for Monero wallet address"))
                        Text(String(localized: "monero.wallet.addressQR.caption", defaultValue: "Scan to receive Monero"))
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
                }

                LabeledContent(
                    String(localized: "monero.wallet.restoreHeight", defaultValue: "Restore height"),
                    value: info.restoreHeight.formatted()
                )
                .font(.caption2)
                .foregroundStyle(palette.secondary)
                .accessibilityIdentifier("monero.wallet.restoreHeight")
            }
        }
    }

    private func recoveryCard(_ phrase: String) -> some View {
        ThemedCard {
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
        }
    }

    private var syncCard: some View {
        ThemedCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(String(localized: "monero.sync.title", defaultValue: "Network sync"), systemImage: "arrow.triangle.2.circlepath")
                        .font(.headline)
                    Spacer()
                    if let walletSnapshot {
                        Label(syncStatusTitle(for: walletSnapshot), systemImage: syncStatusSymbol(for: walletSnapshot))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(syncStatusColor(for: walletSnapshot))
                            .accessibilityIdentifier("monero.sync.status")
                    } else if isSyncing {
                        Label(String(localized: "monero.sync.status.inProgress", defaultValue: "Syncing"), systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondary)
                    }
                }

                TextField(
                    String(localized: "monero.sync.daemon", defaultValue: "HTTPS daemon URL"),
                    text: $daemonAddress
                )
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)

                Text(String(localized: "monero.sync.privacy", defaultValue: "HTTPS daemon. Uses Bitchat’s network and privacy settings."))
                    .font(.caption)
                    .foregroundStyle(palette.secondary)

                HStack(spacing: 10) {
                    Button {
                        Task { await synchronizeWallet() }
                    } label: {
                        Group {
                            if isBusy {
                                HStack(spacing: 8) {
                                    ProgressView().controlSize(.small)
                                    Text(String(localized: "monero.sync.inProgress", defaultValue: "Syncing…"))
                                }
                            } else {
                                Label(String(localized: "monero.sync.action.short", defaultValue: "Sync"), systemImage: "arrow.clockwise")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        showRescanConfirmation = true
                    } label: {
                        Label(String(localized: "monero.rescan.action.short", defaultValue: "Rescan"), systemImage: "arrow.counterclockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isBusy || daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityHint(String(localized: "monero.rescan.accessibilityHint", defaultValue: "Scans again from the wallet restore height."))
                }

                if isSyncing {
                    if let syncProgress {
                        HStack(spacing: 8) {
                            ProgressView()
                                .controlSize(.small)
                            Text("\(String(localized: "monero.sync.progressLabel", defaultValue: "Wallet height")) \(syncProgress.walletHeight.formatted()) / \(syncProgress.daemonHeight.formatted())")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(palette.secondary)
                            .accessibilityIdentifier("monero.sync.progress")
                        }
                    } else {
                        Label(String(localized: "monero.sync.connecting", defaultValue: "Connecting to daemon…"), systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                            .accessibilityIdentifier("monero.sync.progress")
                    }
                }

                if let walletSnapshot {
                    HStack(spacing: 8) {
                        Text(String(localized: "monero.sync.walletHeight", defaultValue: "Wallet"))
                        Text(walletSnapshot.walletHeight.formatted())
                            .monospacedDigit()
                        Text("·")
                        Text(String(localized: "monero.sync.daemonHeight", defaultValue: "Daemon"))
                        Text(walletSnapshot.daemonHeight.formatted())
                            .monospacedDigit()
                    }
                    .font(.caption2)
                    .foregroundStyle(palette.secondary)
                }
            }
        }
    }

    private var sendCard: some View {
        ThemedCard {
            VStack(alignment: .leading, spacing: 12) {
                Label(String(localized: "monero.send.title", defaultValue: "Send XMR"), systemImage: "arrow.up.right.circle")
                    .font(.headline)
                TextField(String(localized: "monero.send.destination", defaultValue: "Recipient Monero address"), text: $destinationInput)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                TextField(String(localized: "monero.send.amount", defaultValue: "Amount in XMR"), text: $amountInput)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                Text(String(localized: "monero.send.warning", defaultValue: "Check the recipient address carefully. Monero transfers cannot be reversed."))
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                Button {
                    Task { await requestTransferQuote() }
                } label: {
                    Label(String(localized: "monero.send.review", defaultValue: "Review transfer"), systemImage: "checkmark.shield")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isBusy || daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                if let transferStatus {
                    Text(transferStatus)
                        .font(.footnote)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("monero.send.status")
                }
            }
        }
    }

    private var importSignedTransactionCard: some View {
        ThemedCard {
            VStack(alignment: .leading, spacing: 12) {
                Label(String(localized: "monero.import.title", defaultValue: "Import signed transaction"), systemImage: "square.and.arrow.down")
                    .font(.headline)
                Text(String(localized: "monero.import.description", defaultValue: "Paste a Base64 signed transaction. It will only be broadcast after you review and confirm."))
                    .font(.footnote)
                    .foregroundStyle(palette.secondary)
                TextField(String(localized: "monero.import.placeholder", defaultValue: "Base64 signed transaction"), text: $signedTransactionInput, axis: .vertical)
                    .font(.system(.footnote, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(3...8)
                    .accessibilityIdentifier("monero.import.signedTransaction")
                Button {
                    reviewSignedTransaction()
                } label: {
                    Label(String(localized: "monero.import.review", defaultValue: "Review and broadcast"), systemImage: "checkmark.shield")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isBusy || signedTransactionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("monero.import.review")
            }
        }
    }

    private func transactionHistoryCard(_ snapshot: BitMonero.WalletSnapshot) -> some View {
        ThemedCard {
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
        }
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

            Button {
                selectedTransaction = transaction
            } label: {
                Label(String(localized: "monero.history.details", defaultValue: "Transaction details"), systemImage: "chevron.right")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.secondary)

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
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            walletInfo = try await MoneroWalletService.open()
        } catch BitMonero.WalletError.walletNotFound {
            // A new wallet can be created or restored from the setup screen.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func submitSignedTransaction() async {
        let signedTransaction = signedTransactionInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !signedTransaction.isEmpty else { return }
        await performWalletOperation {
            try await MoneroWalletService.submitSignedTransaction(
                base64: signedTransaction,
                daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            transferStatus = String(localized: "monero.import.success", defaultValue: "Signed transaction broadcast.")
            signedTransactionInput = ""
        }
    }

    private func reviewSignedTransaction() {
        let signedTransaction = signedTransactionInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard signedTransaction.utf8.count <= 1_500_000,
              let decoded = Data(base64Encoded: signedTransaction, options: []),
              !decoded.isEmpty,
              decoded.count <= 1_000_000 else {
            errorMessage = String(localized: "monero.import.invalid", defaultValue: "Enter a valid Base64 signed transaction up to 1 MB.")
            return
        }
        signedTransactionInput = signedTransaction
        errorMessage = nil
        showSignedTransactionConfirmation = true
    }

    private func transactionDetailsSheet(_ transaction: BitMonero.TransactionSnapshot) -> some View {
        NavigationStack {
            List {
                detailValue(String(localized: "monero.history.status", defaultValue: "Status"), transactionStatus(transaction))
                detailValue(
                    String(localized: "monero.history.direction", defaultValue: "Direction"),
                    transaction.isIncoming
                        ? String(localized: "monero.history.received", defaultValue: "Received")
                        : String(localized: "monero.history.sent", defaultValue: "Sent")
                )
                detailValue(String(localized: "monero.history.amount", defaultValue: "Amount"), "\(formattedXMR(transaction.amount)) XMR")
                detailValue(String(localized: "monero.history.feeLabel", defaultValue: "Fee"), "\(formattedXMR(transaction.fee)) XMR")
                detailValue(String(localized: "monero.history.blockHeight", defaultValue: "Block height"), String(transaction.blockHeight))
                detailValue(String(localized: "monero.history.confirmationsLabel", defaultValue: "Confirmations"), String(transaction.confirmations))
                detailValue(
                    String(localized: "monero.history.timestamp", defaultValue: "Timestamp"),
                    Date(timeIntervalSince1970: TimeInterval(transaction.timestamp)).formatted(date: .abbreviated, time: .shortened)
                )
                Section(String(localized: "monero.history.txID", defaultValue: "Transaction ID")) {
                    Text(transaction.id)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                    Button(String(localized: "monero.history.copyTxID", defaultValue: "Copy transaction ID")) {
                        UIPasteboard.general.string = transaction.id
                    }
                }
            }
            .navigationTitle(String(localized: "monero.history.detailsTitle", defaultValue: "Transaction details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "common.done", defaultValue: "Done")) {
                        selectedTransaction = nil
                    }
                }
            }
        }
    }

    private func detailValue(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value)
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
        do {
            let existingWallet = walletInfo != nil
                ? true
                : try await MoneroWalletService.walletExists()
            if existingWallet {
                showReplaceConfirmation = true
                return
            }
        } catch {
            errorMessage = String(describing: error)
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
            try await syncRestoredWalletIfNodeIsConfigured()
        }
    }

    private func replaceWallet() async {
        guard let height = UInt64(restoreHeight) else { return }
        await performWalletOperation {
            walletInfo = try await MoneroWalletService.replace(
                seed: restoreSeed,
                network: selectedNetwork.nativeValue,
                restoreHeight: height
            )
            walletSnapshot = nil
            showAddressQRCode = false
            recoveryPhrase = nil
            showingRestore = false
            restoreSeed = ""
            try await syncRestoredWalletIfNodeIsConfigured()
        }
    }

    private func syncRestoredWalletIfNodeIsConfigured() async throws {
        let daemon = daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !daemon.isEmpty else { return }
        isSyncing = true
        defer { isSyncing = false }
        walletSnapshot = try await synchronizeWalletSnapshot(daemonAddress: daemon)
    }

    private func deleteWallet() async {
        await performWalletOperation {
            try await MoneroWalletService.delete()
            walletInfo = nil
            walletSnapshot = nil
            recoveryPhrase = nil
            transferStatus = nil
            destinationInput = ""
            amountInput = ""
            showAddressQRCode = false
        }
    }

    private func revealRecoveryPhrase() async {
        await performWalletOperation { recoveryPhrase = try await MoneroWalletService.recoveryPhrase() }
    }

    private func synchronizeWallet() async {
        await performWalletOperation {
            isSyncing = true
            defer { isSyncing = false }
            walletSnapshot = try await synchronizeWalletSnapshot(
                daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
    }

    private var syncProgressReporter: @Sendable (BitMonero.WalletSyncProgress) -> Void {
        { progress in
            Task { @MainActor in
                self.syncProgress = progress
            }
        }
    }

    private func synchronizeWalletSnapshot(daemonAddress: String) async throws -> BitMonero.WalletSnapshot {
        syncProgress = nil
        automaticSync.noteSyncAttemptStarted()
        let snapshot = try await MoneroWalletService.synchronize(
            daemonAddress: daemonAddress,
            progress: syncProgressReporter
        )
        if let walletInfo {
            automaticSync.record(snapshot, for: walletInfo)
        }
        return snapshot
    }

    private func rescanWallet() async {
        guard let walletInfo else { return }
        await performWalletOperation {
            walletSnapshot = nil
            let daemon = daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            isSyncing = true
            defer { isSyncing = false }
            syncProgress = nil
            try await MoneroWalletService.rescan(
                restoreHeight: walletInfo.restoreHeight,
                daemonAddress: daemon,
                progress: syncProgressReporter
            )
            walletSnapshot = try await synchronizeWalletSnapshot(daemonAddress: daemon)
        }
    }

    private func requestTransferQuote() async {
        guard let amount = MoneroAmountCodec.parse(amountInput), amount > 0 else {
            errorMessage = String(localized: "monero.send.invalidAmount", defaultValue: "Enter an amount greater than zero with up to 12 decimal places.")
            return
        }
        let destination = destinationInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let walletInfo, BitMonero.isValidAddress(destination, network: walletInfo.network) else {
            errorMessage = String(localized: "monero.send.invalidAddress", defaultValue: "Enter a valid address for this wallet’s network.")
            return
        }
        await performWalletOperation {
            let quote = try await MoneroWalletService.estimateTransfer(
                destinationAddress: destination,
                amount: amount,
                daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            transferQuote = quote
            reviewedDestination = destination
            reviewedAmount = amount
            showTransferConfirmation = true
        }
    }

    private func sendTransfer() async {
        guard let transferQuote, let destination = reviewedDestination, let amount = reviewedAmount else { return }
        await performWalletOperation {
            let receipt = try await MoneroWalletService.sendTransfer(
                destinationAddress: destination,
                amount: amount,
                maximumFee: transferQuote.fee,
                daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            self.transferQuote = nil
            self.reviewedDestination = nil
            self.reviewedAmount = nil
            amountInput = ""
            destinationInput = ""
            transferStatus = String(
                format: String(localized: "monero.send.sent", defaultValue: "Transfer broadcast. TxID: %@"),
                receipt.transactionIDs.joined(separator: ", ")
            )
            onTransferSent?(receipt, destination, amount)
            if !receipt.walletStored {
                transferStatus = String(localized: "monero.send.storageWarning", defaultValue: "Transfer was broadcast, but wallet state could not be saved. Sync before sending again.")
            }
            isSyncing = true
            do {
                walletSnapshot = try await synchronizeWalletSnapshot(
                    daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                )
            } catch {
                // The broadcast already succeeded; keep its TxID visible if refresh fails.
            }
            isSyncing = false
        }
    }

    private func prepareTransactionForChat() async {
        guard let transferQuote,
              let destination = reviewedDestination,
              let amount = reviewedAmount,
              let onPreparedTransaction else { return }
        await performWalletOperation {
            let prepared = try await MoneroWalletService.createSignedTransaction(
                destinationAddress: destination,
                amount: amount,
                maximumFee: transferQuote.fee,
                daemonAddress: daemonAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            onPreparedTransaction(prepared)
            self.transferQuote = nil
            self.reviewedDestination = nil
            self.reviewedAmount = nil
            amountInput = ""
            destinationInput = ""
            transferStatus = String(
                format: String(localized: "monero.send.prepared", defaultValue: "Signed transaction %@ sent in chat. It has not been broadcast."),
                prepared.id
            )
        }
    }

    private func syncStatusTitle(for snapshot: BitMonero.WalletSnapshot) -> String {
        if isSyncing {
            return String(localized: "monero.sync.status.inProgress", defaultValue: "Syncing")
        }
        return snapshot.isSynchronized
            ? String(localized: "monero.sync.status.complete", defaultValue: "Synchronized")
            : String(localized: "monero.sync.status.needsSync", defaultValue: "Needs sync")
    }

    private func syncStatusSymbol(for snapshot: BitMonero.WalletSnapshot) -> String {
        if isSyncing || !snapshot.isSynchronized { return "arrow.triangle.2.circlepath" }
        return "checkmark.circle.fill"
    }

    private func syncStatusColor(for snapshot: BitMonero.WalletSnapshot) -> Color {
        guard snapshot.isSynchronized && !isSyncing else { return palette.secondary }
        return .green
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

    private func networkRawValue(_ network: BitMonero.Network) -> String {
        switch network {
        case .mainnet: "mainnet"
        case .testnet: "testnet"
        case .stagenet: "stagenet"
        }
    }
}
#endif
