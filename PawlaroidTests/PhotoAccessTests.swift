import Photos
import Testing
@testable import Pawlaroid

@MainActor
private final class FakePhotoKit {
    var status: PHAuthorizationStatus
    var askCount = 0
    var whileAsking: () async -> Void = {}

    init(_ status: PHAuthorizationStatus) {
        self.status = status
    }

    func access(answer: PHAuthorizationStatus = .authorized) -> PhotoAccess {
        PhotoAccess(
            readStatus: { self.status },
            ask: {
                self.askCount += 1
                await self.whileAsking()
                self.status = answer
                return answer
            })
    }
}

@MainActor
struct PhotoAccessTests {
    @Test("Each status shows its own problem, or none", arguments: [
        (.notDetermined, nil), (.authorized, nil), (.limited, .limited), (.denied, .off), (.restricted, .restricted),
    ] as [(PHAuthorizationStatus, PhotoAccess.Problem?)])
    func problems(status: PHAuthorizationStatus, problem: PhotoAccess.Problem?) {
        #expect(FakePhotoKit(status).access().problem == problem)
    }

    @Test("Photos can be seen with full or limited access", arguments: [
        (.notDetermined, false), (.authorized, true), (.limited, true), (.denied, false), (.restricted, false),
    ] as [(PHAuthorizationStatus, Bool)])
    func canSeePhotos(status: PHAuthorizationStatus, canSee: Bool) {
        #expect(FakePhotoKit(status).access().canSeePhotos == canSee)
    }

    @Test("The first update asks, and the answer shows")
    func asks() async {
        let photoKit = FakePhotoKit(.notDetermined)
        let access = photoKit.access(answer: .limited)
        await access.update()
        #expect(photoKit.askCount == 1)
        #expect(access.problem == .limited)
    }

    @Test("Coming back to the front while the prompt is up, or after it's answered, doesn't ask again")
    func asksOnce() async {
        let photoKit = FakePhotoKit(.notDetermined)
        let access = photoKit.access(answer: .denied)
        photoKit.whileAsking = { if photoKit.askCount == 1 { await access.update() } }
        await access.update()
        await access.update()
        #expect(photoKit.askCount == 1)
        #expect(access.problem == .off)
    }

    @Test("Doesn't ask when there's already an answer", arguments: [.authorized, .limited, .denied, .restricted] as [PHAuthorizationStatus])
    func alreadyAnswered(status: PHAuthorizationStatus) async {
        let photoKit = FakePhotoKit(status)
        await photoKit.access().update()
        #expect(photoKit.askCount == 0)
    }

    @Test("A change made in Settings shows on the next update")
    func changedInSettings() async {
        let photoKit = FakePhotoKit(.denied)
        let access = photoKit.access()
        #expect(access.problem == .off)
        photoKit.status = .authorized
        await access.update()
        #expect(access.problem == nil)
        photoKit.status = .limited
        await access.update()
        #expect(access.problem == .limited)
    }
}
