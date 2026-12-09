#if os(iOS) && canImport(BitMonero)
import BitMonero
import Combine
import Foundation

/// Keeps an existing wallet current while Bitchat is active. It uses the same
/// explicit network hold and Tor policy as a user-started wallet sync, and
/// stops scheduling work as soon as the app leaves the foreground.
@MainActor
final class MoneroForegroundSyncCoordinator: ObservableObject {
    static let shared = MoneroForegroundSyncCoordinator()

    private let defaults: UserDefaults
    private var task: Task<Void, Never>?
    @Published private(set) var walletInfo: BitMonero.WalletInfo?
    @Published private(set) var snapshot: BitMonero.WalletSnapshot?
    @Published private(set) var progress: BitMonero.WalletSyncProgress?
    @Published private(set) var isSyncing = false
    @Published private(set) var lastError: String?
    private var lastSyncAttemptAt: Date?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func setAppActive(_ isActive: Bool) {
        guard isActive else {
            task?.cancel()
            task = nil
            return
        }
        guard task == nil else { return }
        task = Task { [weak self] in
            await self?.runWhileActive()
        }
    }

    func record(_ snapshot: BitMonero.WalletSnapshot, for walletInfo: BitMonero.WalletInfo) {
        self.walletInfo = walletInfo
        self.snapshot = snapshot
        progress = nil
        lastError = nil
        lastSyncAttemptAt = Date()
    }

    func noteSyncAttemptStarted() {
        lastSyncAttemptAt = Date()
    }

    private func runWhileActive() async {
        var nextDelay: TimeInterval = 30
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(nextDelay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }

            do {
                let daemon = defaults.string(forKey: "monero.daemon.address")?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !daemon.isEmpty {
                    if try await MoneroWalletService.walletExists() {
                        let elapsedSinceSync = lastSyncAttemptAt.map { Date().timeIntervalSince($0) } ?? .infinity
                        if NetworkActivationService.shared.activationAllowed, elapsedSinceSync >= 30 {
                            lastSyncAttemptAt = Date()
                            let wallet = try await MoneroWalletService.open()
                            if walletInfo != wallet {
                                snapshot = nil
                                progress = nil
                            }
                            walletInfo = wallet
                            isSyncing = true
                            defer { isSyncing = false }
                            snapshot = try await MoneroWalletService.synchronize(
                                daemonAddress: daemon,
                                progress: { [weak self] value in
                                    Task { @MainActor in self?.progress = value }
                                }
                            )
                            progress = nil
                            lastError = nil
                        }
                    } else {
                        walletInfo = nil
                        snapshot = nil
                        progress = nil
                    }
                }
                nextDelay = 30
            } catch {
                lastError = error.localizedDescription
                nextDelay = min(15 * 60, max(30, nextDelay * 2))
            }

        }
    }
}
#endif
