import XCTest
@testable import HostKit

final class SurfaceMountTests: XCTestCase {

    @MainActor func testMountReturnsToken() {
        let surfaces = WindowSurfaces()
        let token = surfaces.mountRaw(in: .inspector)
        XCTAssertTrue(surfaces.mountedTokens.contains(token))
    }

    @MainActor func testUnmountRemovesToken() {
        let surfaces = WindowSurfaces()
        let t1 = surfaces.mountRaw(in: .inspector)
        let t2 = surfaces.mountRaw(in: .inlineBanner)
        surfaces.unmount(t1)
        XCTAssertFalse(surfaces.mountedTokens.contains(t1))
        XCTAssertTrue(surfaces.mountedTokens.contains(t2))
    }

    @MainActor func testUnmountNonexistentTokenIsNoop() {
        let surfaces = WindowSurfaces()
        let fake = MountToken()
        surfaces.unmount(fake) // should not crash
    }

    @MainActor func testMultipleRegions() {
        let surfaces = WindowSurfaces()
        let t1 = surfaces.mountRaw(in: .inspector)
        let t2 = surfaces.mountRaw(in: .floatingPanel)
        let t3 = surfaces.mountRaw(in: .overlay(anchor: "find"))
        XCTAssertEqual(surfaces.mountedTokens.count, 3)
        surfaces.unmount(t2)
        XCTAssertEqual(surfaces.mountedTokens.count, 2)
        XCTAssertTrue(surfaces.mountedTokens.contains(t1))
        XCTAssertTrue(surfaces.mountedTokens.contains(t3))
    }

    @MainActor func testTokenEquality() {
        let t1 = MountToken()
        let t2 = MountToken()
        XCTAssertNotEqual(t1, t2)
        XCTAssertEqual(t1, t1)
    }

    @MainActor func testWindowCloseReleasesViews() {
        // Simulate window lifecycle: mount then unmount all
        var surfaces: WindowSurfaces? = WindowSurfaces()
        weak var weakSurfaces: WindowSurfaces? = surfaces
        let t = surfaces!.mountRaw(in: .inspector)
        surfaces!.unmount(t)
        XCTAssertTrue(surfaces!.mountedTokens.isEmpty)
        surfaces = nil
        XCTAssertNil(weakSurfaces, "WindowSurfaces should be released")
    }
}
