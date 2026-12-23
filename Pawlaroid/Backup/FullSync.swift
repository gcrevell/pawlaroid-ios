import Foundation

struct FullSync: Sendable {
    let api: any AssetAPI
    let store: BackupStore
    var now: @Sendable () -> Date = { .now }

    /// A sync that fails keeps the old index, and throws only when there isn't one or the task was canceled.
    func runIfDue(every days: Int) async throws {
        if let last = try? await store.lastFullSync() {
            let age = now().timeIntervalSince(last)
            if age >= 0, age < Double(days) * 24 * 60 * 60 { return }
        }
        do {
            let assets = try await api.allAssets()
            try await store.replaceAll(with: assets, at: now())
        } catch let error as CancellationError {
            throw error
        } catch {
            if (try? await store.lastFullSync()) == nil { throw error }
        }
    }
}
