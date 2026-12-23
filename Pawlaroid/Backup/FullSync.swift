import Foundation

struct FullSync: Sendable {
    let api: any AssetAPI
    let store: BackupStore
    var now: @Sendable () -> Date = { .now }

    /// A sync that fails keeps the old index, and throws only when there isn't one or the task was canceled.
    func runIfDue(every days: Int) async throws {
        let last = try await store.lastFullSync()
        if let last {
            let age = now().timeIntervalSince(last)
            if age >= 0, age < Double(days) * 24 * 60 * 60 { return }
        }
        do {
            let assets = try await api.allAssets()
            try Task.checkCancellation()
            try await store.replaceAll(with: assets, at: now())
        } catch {
            if last == nil || error is CancellationError { throw error }
        }
    }
}
