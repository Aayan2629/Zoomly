// ZoomEngineTests.swift
// Run in Xcode with Cmd+U. These check the promises auto zoom makes.

import CoreGraphics
import CoreImage
import XCTest
@testable import Zoomly

final class ZoomEngineTests: XCTestCase {
    let s = ZoomSettings()

    func testNoClicksMeansNoZoom() {
        let segs = ZoomEngine.segments(for: [])
        XCTAssertTrue(segs.isEmpty)
        XCTAssertEqual(ZoomEngine.camera(at: 3, segments: segs), .identity)
    }

    func testZoomStartsOnTheClickNotBefore() {
        let click = Click(time: 5, x: 0.2, y: 0.3)
        let segs = ZoomEngine.segments(for: [click])
        XCTAssertEqual(segs.count, 1)
        // Not zoomed a moment before the head start…
        XCTAssertEqual(ZoomEngine.camera(at: 5 - s.leadIn - 0.01, segments: segs).scale, 1)
        // …already moving on the click itself…
        let onClick = ZoomEngine.camera(at: 5, segments: segs).scale
        XCTAssertGreaterThan(onClick, 1)
        XCTAssertLessThan(onClick, s.scale)
        // …and fully in once the zoom-in time has passed.
        XCTAssertEqual(ZoomEngine.camera(at: 5 - s.leadIn + s.zoomIn, segments: segs).scale, s.scale, accuracy: 1e-9)
    }

    func testAimsAtTheClick() {
        let segs = ZoomEngine.segments(for: [Click(time: 2, x: 0.8, y: 0.25)])
        let cam = ZoomEngine.camera(at: 2.5, segments: segs)
        XCTAssertEqual(cam.centerX, 0.8, accuracy: 1e-9)
        XCTAssertEqual(cam.centerY, 0.25, accuracy: 1e-9)
    }

    func testHoldsThenZoomsOut() {
        let segs = ZoomEngine.segments(for: [Click(time: 1, x: 0.5, y: 0.5)])
        XCTAssertEqual(ZoomEngine.camera(at: 1 + s.hold - 0.01, segments: segs).scale, s.scale, accuracy: 1e-9)
        XCTAssertLessThan(ZoomEngine.camera(at: 1 + s.hold + s.zoomOut / 2, segments: segs).scale, s.scale)
        XCTAssertEqual(ZoomEngine.camera(at: 1 + s.hold + s.zoomOut + 0.01, segments: segs), .identity)
    }

    func testNearbyClicksShareOneZoomAndThePanGlides() {
        let a = Click(time: 1, x: 0.2, y: 0.2)
        let b = Click(time: 1.5, x: 0.7, y: 0.6)
        let segs = ZoomEngine.segments(for: [b, a]) // order shouldn't matter
        XCTAssertEqual(segs.count, 1)
        XCTAssertEqual(segs[0].clicks, [a, b])
        // Halfway through the glide, the camera is between the two clicks and still fully in.
        let mid = ZoomEngine.camera(at: 1.5 + s.panTime / 2, segments: segs)
        XCTAssertEqual(mid.scale, s.scale, accuracy: 1e-9)
        XCTAssertGreaterThan(mid.centerX, 0.2)
        XCTAssertLessThan(mid.centerX, 0.7)
        // After the glide it's on the new click.
        let after = ZoomEngine.camera(at: 1.5 + s.panTime + 0.01, segments: segs)
        XCTAssertEqual(after.centerX, 0.7, accuracy: 1e-9)
    }

    func testFarApartClicksGetTheirOwnZooms() {
        let segs = ZoomEngine.segments(for: [Click(time: 1, x: 0.5, y: 0.5), Click(time: 10, x: 0.5, y: 0.5)])
        XCTAssertEqual(segs.count, 2)
        XCTAssertLessThanOrEqual(segs[0].end, segs[1].start)
        XCTAssertEqual(segs[1].start, 10 - s.leadIn, accuracy: 1e-9)
    }

    func testClickAtTheVeryStartDoesNotGoNegative() {
        let segs = ZoomEngine.segments(for: [Click(time: 0.01, x: 0.5, y: 0.5)])
        XCTAssertEqual(segs[0].start, 0)
    }

    func testOffsetNeverShowsPastTheEdges() {
        // Click in the far top-left corner: the picture may only slide as far as the zoom allows.
        let cam = CameraState(scale: 2, centerX: 0, centerY: 0)
        let (dx, dy) = ZoomEngine.offset(for: cam, width: 1000, height: 600)
        XCTAssertEqual(dx, 500, accuracy: 1e-9)  // (2 - 1) × 1000 / 2
        XCTAssertEqual(dy, 300, accuracy: 1e-9)  // (2 - 1) × 600 / 2
        // A click in the middle needs no sliding.
        let centre = ZoomEngine.offset(for: CameraState(scale: 2, centerX: 0.5, centerY: 0.5), width: 1000, height: 600)
        XCTAssertEqual(centre.0, 0, accuracy: 1e-9)
        XCTAssertEqual(centre.1, 0, accuracy: 1e-9)
    }
    // MARK: Export transform (Stage 2)

    func testExportPutsTheClickInTheMiddleOfTheFrame() {
        // Frame pixels have y pointing UP. A click a quarter in from the top-left…
        let cam = CameraState(scale: 2, centerX: 0.25, centerY: 0.25)
        let t = ZoomEngine.frameTransform(for: cam, width: 1000, height: 600)
        let clickInPixels = CGPoint(x: 250, y: 600 - 150)
        let p = clickInPixels.applying(t)
        XCTAssertEqual(p.x, 500, accuracy: 1e-6) // …lands in the middle of the exported frame
        XCTAssertEqual(p.y, 300, accuracy: 1e-6)
    }

    func testExportNeverShowsEmptyEdges() {
        // Zoomed into the top-left corner: the frame's corners must still be covered by the video.
        let t = ZoomEngine.frameTransform(for: CameraState(scale: 2, centerX: 0, centerY: 0), width: 1000, height: 600)
        let topLeft = CGPoint(x: 0, y: 600).applying(t)
        XCTAssertEqual(topLeft.x, 0, accuracy: 1e-6)
        XCTAssertEqual(topLeft.y, 600, accuracy: 1e-6)
    }

    func testExportNotZoomedLeavesTheFrameAlone() {
        let t = ZoomEngine.frameTransform(for: .identity, width: 1000, height: 600)
        XCTAssertTrue(t.isIdentity)
    }

    func testExportFileNameSitsNextToTheOriginal() {
        let original = URL(fileURLWithPath: "/Users/me/Movies/Zoomly/Zoomly 2026-12-09 at 14.05.33.mp4")
        XCTAssertEqual(
            Exporter.outputURL(for: original).lastPathComponent,
            "Zoomly 2026-12-09 at 14.05.33 zoomed.mp4"
        )
    }
    // MARK: Style (Stage 3)

    func testNoPaddingFillsTheWholeFrame() {
        let r = FrameRenderer.screenRect(canvas: CGSize(width: 1000, height: 600), padding: 0)
        XCTAssertEqual(r, CGRect(x: 0, y: 0, width: 1000, height: 600))
    }

    func testPaddingKeepsTheScreenShapeAndCentresIt() {
        let r = FrameRenderer.screenRect(canvas: CGSize(width: 1000, height: 600), padding: 0.1)
        XCTAssertEqual(r.width / r.height, 1000.0 / 600.0, accuracy: 1e-9) // same shape, not squashed
        XCTAssertEqual(r.width, 800, accuracy: 1e-9)
        XCTAssertEqual(r.midX, 500, accuracy: 1e-9)
        XCTAssertEqual(r.midY, 300, accuracy: 1e-9)
    }

    func testFinishedFrameIsTheSameSizeAsTheRecording() {
        let canvas = CGSize(width: 320, height: 200)
        let frame = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: canvas))
        let style = FrameStyle()
        let backdrop = FrameRenderer.backdropImage(style.backdrop, canvas: canvas)
        XCTAssertNotNil(backdrop)
        let out = FrameRenderer.compose(
            frame: frame, camera: CameraState(scale: 1.5, centerX: 0.3, centerY: 0.3),
            style: style, backdrop: backdrop
        )
        XCTAssertEqual(out.extent, CGRect(origin: .zero, size: canvas))
    }

    func testStyleIsRememberedExactly() throws {
        let style = FrameStyle(backdrop: .color(RGB(0x5EEAD4)), padding: 0.08, cornerRadius: 0.02, shadow: 0.3)
        let copy = try JSONDecoder().decode(FrameStyle.self, from: JSONEncoder().encode(style))
        XCTAssertEqual(copy, style)
    }
}
