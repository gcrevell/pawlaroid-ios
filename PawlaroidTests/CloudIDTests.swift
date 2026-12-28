import Photos
import Synchronization
import Testing
@testable import Pawlaroid

struct CloudIDTests {
    @Test("Photos are looked up in batches, and the answers are joined")
    func batches() async throws {
        let library = FakePhotoLibrary { .success("cloud:\($0)") }

        let cloudIds = try await library.cloudIds(of: ["a", "b", "c", "d", "e"], batchSize: 2)

        #expect(library.asked == [["a", "b"], ["c", "d"], ["e"]])
        #expect(cloudIds == ["a": "cloud:a", "b": "cloud:b", "c": "cloud:c", "d": "cloud:d", "e": "cloud:e"])
    }

    @Test("A photo that isn't in iCloud has no cloud ID, and one whose lookup failed is left out")
    func withoutCloudId() async throws {
        let library = FakePhotoLibrary { localId in
            switch localId {
            case "here": .failure(PHPhotosError(.identifierNotFound))
            case "failed": .failure(PHPhotosError(.networkError))
            default: .success("cloud:\(localId)")
            }
        }

        #expect(try await library.cloudIds(of: ["a", "here", "failed"]) == ["a": "cloud:a", "here": nil])
    }

    @Test("With no photos, PhotoKit isn't asked")
    func noPhotos() async throws {
        let library = FakePhotoLibrary { .success($0) }
        #expect(try await library.cloudIds(of: []) == [:])
        #expect(library.asked == [])
    }

    @Test("A canceled lookup stops before the next batch")
    func canceled() async throws {
        let library = FakePhotoLibrary { localId in
            withUnsafeCurrentTask { $0?.cancel() }
            return .success(localId)
        }
        let lookup = Task { try await library.cloudIds(of: ["a", "b"], batchSize: 1) }

        await #expect(throws: CancellationError.self) { try await lookup.value }

        #expect(library.asked == [["a"]])
    }
}

private final class FakePhotoLibrary: PhotoLibrary {
    private let mapping: @Sendable (String) -> Result<String, any Error>
    private let batches = Mutex<[[String]]>([])

    init(mapping: @escaping @Sendable (String) -> Result<String, any Error>) { self.mapping = mapping }

    var asked: [[String]] { batches.withLock { $0 } }

    func photos(for settings: BackupSettings?) -> [LibraryPhoto] { [] }

    func cloudIdMappings(of localIds: [String]) -> [String: Result<String, any Error>] {
        batches.withLock { $0.append(localIds) }
        return Dictionary(uniqueKeysWithValues: localIds.map { ($0, mapping($0)) })
    }

    func fileTypes(of localIds: [String]) -> [String: Set<PHAssetResourceType>] { [:] }
    func asset(_ localId: String) -> PHAsset? { nil }
}
