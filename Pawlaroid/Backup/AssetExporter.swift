import CryptoKit
import Photos
import Synchronization

struct ExportedFile: Sendable {
    /// Its name in the store's `exports` folder, which no other export ever has. Nil when the server had the file, so it wasn't exported.
    let export: String?
    let description: AssetDescription.File
}

enum ExportError: Error {
    /// iCloud couldn't be reached, so trying again later can work.
    case lostConnection
}

struct AssetExporter: Sendable {
    let folder: URL
    var manager = PHAssetResourceManager.default()
    /// Gets how much of the photo has come from iCloud, from 0 to 1, and 0 once it's exported.
    var downloaded: @Sendable (Double) -> Void = { _ in }

    /// Empty when the rules leave out every file the asset has.
    func export(_ asset: PHAsset, rules: BackupRules, stored: [StoredAsset.File]) async throws -> [ExportedFile] {
        try await export(PHAssetResource.assetResources(for: asset), rules: rules, stored: stored)
    }

    /// Exports only what `stored` doesn't have. Leaves no files behind when it fails or its task is canceled.
    func export(_ resources: sending [PHAssetResource], rules: BackupRules, stored: [StoredAsset.File] = []) async throws -> [ExportedFile] {
        let types = rules.fileTypes(from: Set(resources.map(\.type)))
        let wanted = resources.filter { types.contains($0.type) }
        let usable = stored.filter { $0.isNewest != false || AssetDescription.FileType(rawValue: $0.type)?.isFromEdit == false }
        // An older server doesn't say which files are the newest edit's, so with several of a type there's no telling.
        let known = Dictionary(grouping: usable, by: \.type).compactMapValues { $0.count == 1 ? $0[0].sha256 : nil }
        var names: [String] = []
        var files: [ExportedFile] = [], edit: [ExportedFile] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The small file that describes the edit says whether the full-size ones changed. An original never does.
            let sorted = wanted.filter { $0.type == .adjustmentData } + wanted.filter { $0.type != .adjustmentData }
            defer { downloaded(0) }
            for (index, resource) in sorted.enumerated() {
                guard let type = AssetDescription.FileType(resource.type) else { continue }
                let isSameEdit = edit.contains { $0.description.sha256 == known[$0.description.type.rawValue] }
                if type != .adjustmentData, !type.isFromEdit || isSameEdit, let sha256 = known[type.rawValue], let size = resource.dataSize, size > 0 {
                    files.append(ExportedFile(export: nil, description: .init(resource, type, size: size, sha256: sha256)))
                    continue
                }
                let name = UUID().uuidString
                names.append(name)
                let (size, sha256) = try await write(resource, to: folder.appending(path: name)) { [downloaded, count = sorted.count] share in
                    downloaded((Double(index) + share) / Double(count))
                }
                let file = ExportedFile(export: name, description: .init(resource, type, size: size, sha256: sha256.hex))
                if type == .adjustmentData { edit.append(file) } else { files.append(file) }
            }
            return files + edit
        } catch {
            delete(names)
            throw Self.isLostConnection(error) ? ExportError.lostConnection : error
        }
    }

    func delete(_ exports: some Sequence<String>) {
        for name in exports { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    private func write(
        _ resource: PHAssetResource, to url: URL, downloaded: @escaping @Sendable (Double) -> Void
    ) async throws -> (size: Int, sha256: SHA256Digest) {
        try Data().write(to: url, options: .withoutOverwriting)
        let output = Mutex(Output(file: try FileHandle(forWritingTo: url)))
        defer { output.withLock { try? $0.file.close() } }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        options.progressHandler = downloaded
        let (finished, completion) = AsyncThrowingStream.makeStream(of: Void.self)
        let request = manager.requestData(for: resource, options: options) { piece in
            do {
                try output.withLock { try $0.append(piece) }
            } catch {
                completion.finish(throwing: error)
            }
        } completionHandler: { error in
            completion.finish(throwing: error)
        }
        do {
            for try await _ in finished {}
            try Task.checkCancellation()
        } catch {
            manager.cancelDataRequest(request)
            throw error
        }
        return output.withLock { ($0.size, $0.hash.finalize()) }
    }

    private static func isLostConnection(_ error: any Error) -> Bool {
        switch error {
        case PHPhotosError.networkError, PHPhotosError.networkAccessRequired, is URLError: true
        default: (error as NSError).underlyingErrors.contains(where: isLostConnection)
        }
    }
}

private struct Output {
    let file: FileHandle
    var hash = SHA256()
    var size = 0

    mutating func append(_ piece: Data) throws {
        try file.write(contentsOf: piece)
        hash.update(data: piece)
        size += piece.count
    }
}

private extension AssetDescription.File {
    init(_ resource: PHAssetResource, _ type: AssetDescription.FileType, size: Int, sha256: String) {
        self.init(
            type: type, originalFilename: resource.filename ?? type.rawValue, uti: resource.contentType.identifier, size: size, sha256: sha256)
    }
}

extension AssetDescription.FileType {
    init?(_ type: PHAssetResourceType) {
        switch type {
        case .photo: self = .photo
        case .video: self = .video
        case .pairedVideo: self = .pairedVideo
        case .alternatePhoto: self = .alternatePhoto
        case .fullSizePhoto: self = .fullSizePhoto
        case .fullSizeVideo: self = .fullSizeVideo
        case .fullSizePairedVideo: self = .fullSizePairedVideo
        case .adjustmentData: self = .adjustmentData
        default: return nil
        }
    }
}
