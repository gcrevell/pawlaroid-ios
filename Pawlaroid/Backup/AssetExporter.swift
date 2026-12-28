import CryptoKit
import Photos
import Synchronization

struct ExportedFile: Sendable {
    /// Its name in the store's `exports` folder, which no other export ever has.
    let export: String
    let description: AssetDescription.File
}

enum ExportError: Error {
    /// iCloud couldn't be reached, so trying again later can work.
    case lostConnection
}

struct AssetExporter: Sendable {
    let folder: URL
    var manager = PHAssetResourceManager.default()

    /// Empty when the rules leave out every file the asset has.
    func export(_ asset: PHAsset, rules: BackupRules) async throws -> [ExportedFile] {
        try await export(PHAssetResource.assetResources(for: asset), rules: rules)
    }

    /// Leaves no files behind when it fails or its task is canceled.
    func export(_ resources: sending [PHAssetResource], rules: BackupRules) async throws -> [ExportedFile] {
        let types = rules.fileTypes(from: Set(resources.map(\.type)))
        var names: [String] = []
        var files: [ExportedFile] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for resource in resources where types.contains(resource.type) {
                guard let type = AssetDescription.FileType(resource.type) else { continue }
                let name = UUID().uuidString
                names.append(name)
                let (size, sha256) = try await write(resource, to: folder.appending(path: name))
                files.append(ExportedFile(export: name, description: AssetDescription.File(
                    type: type,
                    originalFilename: resource.filename ?? type.rawValue,
                    uti: resource.contentType.identifier,
                    size: size,
                    sha256: sha256
                )))
            }
            return files
        } catch {
            delete(names)
            throw Self.isLostConnection(error) ? ExportError.lostConnection : error
        }
    }

    func delete(_ exports: some Sequence<String>) {
        for name in exports { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    private func write(_ resource: PHAssetResource, to url: URL) async throws -> (size: Int, sha256: SHA256Digest) {
        try Data().write(to: url, options: .withoutOverwriting)
        let output = Mutex(Output(file: try FileHandle(forWritingTo: url)))
        defer { output.withLock { try? $0.file.close() } }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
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

private extension AssetDescription.FileType {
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
