import CryptoKit
import Foundation
import Testing
@testable import Pawlaroid

struct AssetAPITests {
    private let hash = SHA256.hash(data: Data("abc".utf8))
    private let hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private let declared = #"{"asset":{"id":7},"missing":[]}"#

    private func sentJSON(_ stub: StubServer) throws -> [NSDictionary] {
        try stub.bodies.map { body in
            let sent = try #require(body)
            return try #require(JSONSerialization.jsonObject(with: sent) as? NSDictionary)
        }
    }

    private func photo(cloudId: String? = nil, takenAt: Date? = nil, modifiedAt: Date? = nil) -> AssetDescription {
        AssetDescription(
            cloudId: cloudId, localId: "A/L0/001", originalFilename: "IMG_1.HEIC", mediaType: .image, mediaSubtypes: 0,
            burstId: nil, burstSelection: 0, representsBurst: false, takenAt: takenAt, modifiedAt: modifiedAt, location: nil,
            width: nil, height: nil, durationMs: nil, favorite: false, hidden: false,
            files: [.init(type: .photo, originalFilename: "IMG_1.HEIC", uti: "public.heic", size: 3, sha256: hash.hex)]
        )
    }

    @Test("lookup posts both lists of IDs and reads the stored assets")
    func lookupReadsStoredAssets() async throws {
        let stub = StubServer(status: 200, body: """
        {"assets":[
            {"cloudId":"cloud:1","localId":"A/L0/001","id":3,"modifiedAt":"2026-12-07T00:20:00.250Z","files":[{"type":"photo","sha256":"\(hex)"}]},
            {"cloudId":null,"localId":"B/L0/001","id":4,"modifiedAt":null,"files":[]}
        ]}
        """)
        let assets = try await stub.client(token: "abc123").lookup(cloudIds: ["cloud:1"], localIds: ["B/L0/001"])
        #expect(assets == [
            StoredAsset(id: 3, cloudId: "cloud:1", localId: "A/L0/001", modifiedAt: Date(timeIntervalSince1970: 1_796_602_800.25), files: [.init(type: "photo", sha256: hex)]),
            StoredAsset(id: 4, cloudId: nil, localId: "B/L0/001", modifiedAt: nil, files: []),
        ])
        #expect(stub.requests.map(\.httpMethod) == ["POST"])
        #expect(stub.requests.first?.url?.path() == "/api/v1/assets/lookup")
        #expect(try sentJSON(stub) == [["cloudIds": ["cloud:1"], "localIds": ["B/L0/001"]]])
    }

    @Test("A stored file says whether it's in the photo's newest description, unless the server is older", arguments: [
        (#","isNewest":true"#, true), (#","isNewest":false"#, false), ("", nil),
    ] as [(String, Bool?)])
    func lookupReadsIsNewest(field: String, expected: Bool?) async throws {
        let stub = StubServer(status: 200, body: """
        {"assets":[{"cloudId":null,"localId":"L","id":1,"modifiedAt":null,"files":[{"type":"photo","sha256":"aa"\(field)}]}]}
        """)
        #expect(try await stub.client().lookup(cloudIds: [], localIds: ["L"]).first?.files == [.init(type: "photo", sha256: "aa", isNewest: expected)])
    }

    @Test("501 IDs go out as two requests with every ID once, and the answers are joined", arguments: [0, 1, 300, 500, 501])
    func lookupInBatches(cloudCount: Int) async throws {
        func answer(_ id: Int) -> String { #"{"assets":[{"cloudId":null,"localId":"L","id":\#(id),"modifiedAt":null,"files":[]}]}"# }
        let stub = StubServer(status: 200, body: answer(1), laterBodies: [answer(2)])
        let cloudIds = (0..<cloudCount).map { "cloud:\($0)" }
        let localIds = (cloudCount..<501).map { "local:\($0)" }
        #expect(try await stub.client().lookup(cloudIds: cloudIds, localIds: localIds).map(\.id) == [1, 2])
        let sent = try sentJSON(stub).map { (cloud: $0["cloudIds"] as? [String] ?? [], local: $0["localIds"] as? [String] ?? []) }
        #expect(sent.map { $0.cloud.count + $0.local.count } == [500, 1])
        #expect(sent.flatMap(\.cloud) == cloudIds)
        #expect(sent.flatMap(\.local) == localIds)
    }

    @Test("Looking up no IDs sends nothing")
    func lookupNothing() async throws {
        let stub = StubServer(status: 200, body: "")
        #expect(try await stub.client().lookup(cloudIds: [], localIds: []) == [])
        #expect(stub.requests.isEmpty)
    }

    @Test("allAssets reads the whole list over its own session, which allows more than 30 seconds")
    func allAssetsReadsTheList() async throws {
        let usual = StubServer(failing: .timedOut)
        let long = StubServer(status: 200, body: """
        {"assets":[
            {"cloudId":"cloud:1","localId":"A/L0/001","id":3,"modifiedAt":"2026-12-07T00:20:00.250Z","files":[{"type":"photo","sha256":"\(hex)"}]},
            {"cloudId":null,"localId":"B/L0/001","id":4,"modifiedAt":null,"files":[]}
        ]}

        """)
        let origin = try #require(URL(string: "http://192.168.1.20:7875"))
        let client = APIClient(origin: origin, token: "abc123", session: usual.client().session, fullListSession: long.client().session)
        #expect(try await client.allAssets() == [
            StoredAsset(id: 3, cloudId: "cloud:1", localId: "A/L0/001", modifiedAt: Date(timeIntervalSince1970: 1_796_602_800.25), files: [.init(type: "photo", sha256: hex)]),
            StoredAsset(id: 4, cloudId: nil, localId: "B/L0/001", modifiedAt: nil, files: []),
        ])
        #expect(long.requests.map(\.httpMethod) == ["GET"])
        #expect(long.requests.first?.url?.path() == "/api/v1/assets")
        #expect(APIClient(origin: origin).fullListSession.configuration.timeoutIntervalForResource == 600)
    }

    @Test("A list that's cut off is an error")
    func allAssetsCutOff() async {
        let cutOff = StubServer(status: 200, body: #"{"assets":[{"cloudId":null,"localId":"L","id":1,"modifiedAt":null,"files":[]}"#)
        await #expect(throws: APIError.notPawlaroid) { try await cutOff.client().allAssets() }
    }

    @Test("declare posts every field, and reads the asset's id and missing files")
    func declareSendsEveryField() async throws {
        let stub = StubServer(status: 201, body: #"{"asset":{"id":7},"missing":[{"type":"pairedVideo","sha256":"\#(hex)"}]}"#)
        let livePhoto = AssetDescription(
            cloudId: "cloud:1", localId: "A/L0/001", originalFilename: "IMG_1.HEIC", mediaType: .image, mediaSubtypes: 8,
            burstId: "burst", burstSelection: 2, representsBurst: true,
            takenAt: Date(timeIntervalSince1970: 1_796_602_800), modifiedAt: Date(timeIntervalSince1970: 1_796_602_800.123),
            location: .init(latitude: 41.5, longitude: -87.25), width: 4032, height: 3024, durationMs: 0, favorite: true, hidden: false,
            files: [.init(type: .pairedVideo, originalFilename: "IMG_1.MOV", uti: "com.apple.quicktime-movie", size: 3, sha256: hash.hex)]
        )
        #expect(try await stub.client(token: "abc123").declare(livePhoto) == DeclaredAsset(id: 7, missing: [.init(type: .pairedVideo, sha256: hex)]))
        #expect(stub.requests.map(\.httpMethod) == ["POST"])
        #expect(stub.requests.first?.url?.path() == "/api/v1/assets")
        #expect(try sentJSON(stub) == [[
            "cloudId": "cloud:1", "localId": "A/L0/001", "originalFilename": "IMG_1.HEIC", "mediaType": "image", "mediaSubtypes": 8,
            "burstId": "burst", "burstSelection": 2, "representsBurst": true,
            "takenAt": "2026-12-07T00:20:00.000Z", "modifiedAt": "2026-12-07T00:20:00.123Z",
            "location": ["latitude": 41.5, "longitude": -87.25], "width": 4032, "height": 3024, "durationMs": 0, "favorite": true, "hidden": false,
            "files": [["type": "pairedVideo", "originalFilename": "IMG_1.MOV", "uti": "com.apple.quicktime-movie", "size": 3, "sha256": hex]],
        ]])
    }

    @Test("What a photo doesn't have goes out as null, not left out")
    func missingDetailsAreNull() async throws {
        let stub = StubServer(status: 200, body: declared)
        _ = try await stub.client().declare(photo())
        let sent = try #require(sentJSON(stub).first)
        #expect(sent.count == 17)
        for key in ["cloudId", "burstId", "takenAt", "modifiedAt", "location", "width", "height", "durationMs"] {
            #expect(sent[key] is NSNull, "\(key)")
        }
    }

    @Test("takenAt has the phone's offset for that date", arguments: [
        (1_783_000_000, "2026-07-02T08:46:40.000-05:00"),
        (1_796_602_800, "2026-12-06T18:20:00.000-06:00"),
    ])
    func takenAtOffset(seconds: Double, expected: String) async throws {
        let stub = StubServer(status: 200, body: declared)
        let chicago = try #require(TimeZone(identifier: "America/Chicago"))
        _ = try await stub.client(timeZone: chicago).declare(photo(takenAt: Date(timeIntervalSince1970: seconds)))
        #expect(try sentJSON(stub).first?["takenAt"] as? String == expected)
    }

    @Test("A file over the size limit reaches the caller with its code")
    func fileTooLarge() async {
        let stub = StubServer(status: 413, body: #"{"error":"IMG_1.HEIC is bigger than this server allows.","code":"file_too_large"}"#)
        await #expect(throws: APIError.rejected("IMG_1.HEIC is bigger than this server allows.", status: 413, code: "file_too_large")) {
            try await stub.client().declare(photo())
        }
    }
}
