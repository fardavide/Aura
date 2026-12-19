#if os(iOS)
import SwiftUI
import Testing
import UIKit

import SnapshotTesting

import TimelineDomain
@testable import TimelinePresentation

@Suite(.serialized)
@MainActor
struct CameraWallTimelineLayoutTests {
    @Test func `given the expanded wide camera wall then bottom previews retain their colour`() async throws {
        // given
        let view = await timelineScreen(cameras: .success(snapshotCameras()), timeline: .success(quietTimelineFixture()))
        let wall = AnyView(view.snapshotEnvironment().environment(\.colorScheme, .light))
        let strategy = Snapshotting<AnyView, UIImage>.image(
            drawHierarchyInKeyWindow: true,
            layout: .device(config: .iPadPro11(.landscape)),
            traits: UITraitCollection(userInterfaceStyle: .light)
        )

        // when
        let screenshot = await withCheckedContinuation { continuation in
            strategy.snapshot(wall).run { continuation.resume(returning: $0) }
        }
        let image = try #require(screenshot.cgImage)

        // then
        // Both offline tiles use the same opaque fill. Sample away from their labels and borders.
        let leading = CGFloat(image.width) * 0.10
        let upper = try green(at: CGPoint(x: leading, y: CGFloat(image.height) * 0.27), in: image)
        let lower = try green(at: CGPoint(x: leading, y: CGFloat(image.height) * 0.55), in: image)
        #expect(abs(upper - lower) <= 2)
    }

    @Test func `given the expanded cameras timeline in its tab then the play button is fully visible`() async throws {
        // given
        let view = await timelineScreen(cameras: .success(snapshotCameras()), timeline: .success(quietTimelineFixture()))
        try await withCamerasTab(view) { window in
            // when
            // Only the transport circle has a wide band of saturated gradient in this area.
            let bottom = window.bounds.insetBy(dx: 20, dy: 0).divided(atDistance: window.bounds.height / 3, from: .maxYEdge).slice
            let deadline = Date(timeIntervalSinceNow: 1)
            var visibleHeight = try visibleGradientHeight(in: window, within: bottom)
            while visibleHeight < 40, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
                visibleHeight = try visibleGradientHeight(in: window, within: bottom)
            }

            // then
            // The 48-point circle has a few antialiased edge rows. SwiftUI's accessibility frame
            // can still report the full bounds even when the bottom is clipped or behind the tab bar.
            #expect(visibleHeight >= 40)
        }
    }

    @Test func `given partially retracted controls in the cameras tab then their lower edge fades`() async throws {
        // given
        let scenario = PartialDisclosureScenario(visibleHeight: 80)
        try await withCamerasTab(scenario.controls) { window in
            // when
            let deadline = Date(timeIntervalSinceNow: 1)
            while scenario.frame == nil, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let frame = try #require(scenario.frame)
            let image = try screenImage(in: window)

            // then
            // Magenta over white leaves the green channel as a direct measure of the fade.
            let body = try green(at: CGPoint(x: frame.midX, y: frame.maxY - 24), in: image)
            let midway = try green(at: CGPoint(x: frame.midX, y: frame.maxY - 12), in: image)
            let edge = try green(at: CGPoint(x: frame.midX, y: frame.maxY - 2), in: image)
            #expect(body < 20)
            #expect((40...220).contains(midway))
            #expect(edge > 180)
        }
    }

    @Test func `given the controls are retracting then they remain visible into the bottom safe area`() async throws {
        // given
        let scenario = PartialDisclosureScenario(visibleHeight: 80)
        try await withCamerasTab(scenario.bottomAnchoredControls) { window in
            // when
            let deadline = Date(timeIntervalSinceNow: 1)
            while scenario.frame == nil, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let viewport = try #require(scenario.frame)
            let belowViewport = CGPoint(x: viewport.minX + 24, y: viewport.maxY + 6)
            try #require(window.bounds.contains(belowViewport))
            let image = try screenImage(in: window)

            // then
            // This leading-edge sample stays clear of the centered tab bar.
            #expect(try green(at: belowViewport, in: image) < 200)
        }
    }

    @Test func `given the controls are nearly collapsed then they fade at the screen edge`() async throws {
        // given
        let visibleHeight: CGFloat = 18
        let scenario = PartialDisclosureScenario(visibleHeight: visibleHeight)
        try await withCamerasTab(scenario.bottomAnchoredControls) { window in
            // when
            let deadline = Date(timeIntervalSinceNow: 1)
            while scenario.frame == nil, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let viewport = try #require(scenario.frame)
            let nearScreenEdge = CGPoint(x: viewport.minX + 24, y: window.bounds.maxY - 12)
            try #require(nearScreenEdge.y > viewport.maxY + visibleHeight)
            let image = try screenImage(in: window)

            // then
            // Beside the floating tab bar, the blended green channel reveals the retracting controls.
            let blendedGreen = try green(at: nearScreenEdge, in: image)
            #expect((40...235).contains(blendedGreen))
        }
    }

    @Test func `given a drag one point short of full expansion then the controls are already opaque near the lower edge`() async throws {
        // given
        let scenario = PartialDisclosureScenario(visibleHeight: 139)
        try await withCamerasTab(scenario.controls) { window in
            // when
            let deadline = Date(timeIntervalSinceNow: 1)
            while scenario.frame == nil, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            let frame = try #require(scenario.frame)
            let image = try screenImage(in: window)

            // then
            // At full height this point is solid magenta. A one-point change in height should
            // not change the opacity of controls three points above the mask edge.
            let nearBottom = try green(at: CGPoint(x: frame.midX, y: frame.maxY - 3), in: image)
            #expect(nearBottom < 40)
        }
    }

    @Test func `given detail video has grown past its card then the mask reveals the live surface outside the card`() async throws {
        let surface = Color(red: 1, green: 0, blue: 1)
            .frame(width: 200, height: 200)
            .mask(alignment: .top) {
                RecordingDetailZoomMask(
                    showsLiveSurface: true, cornerRadius: 0, restingSize: CGSize(width: 120, height: 70), topInset: 30
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.white)

        try await withCamerasTab(surface) { window in
            let image = try screenImage(in: window)
            let center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
            let outsideRestingCard = CGPoint(x: center.x, y: center.y + 55)
            #expect(try green(at: outsideRestingCard, in: image) < 40)
        }
    }

    @Test(arguments: [RecordingSlot.liveStreamFailed, .liveUnavailable])
    func `given live footage is unavailable then Retry is visible in the video area`(slot: RecordingSlot) async throws {
        let overlay = RecordingHeroOverlay(
            state: detailState(instant: snapshotNow, isPlaying: false, slot: slot, isLive: true, isPlayable: false),
            toggleMute: {}, retryLive: {}, livePlayback: nil
        )
        try await withCamerasTab(overlay) { window in
            // The Retry button is the only saturated gradient in the middle of the plain video area.
            let videoArea = window.bounds.insetBy(dx: 24, dy: window.bounds.height / 3)
            let deadline = Date(timeIntervalSinceNow: 1)
            var visibleHeight = try visibleGradientHeight(in: window, within: videoArea)
            while visibleHeight < 16, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
                visibleHeight = try visibleGradientHeight(in: window, within: videoArea)
            }
            #expect(visibleHeight >= 16)
        }
    }

    @Test func `given no live source when recordings fail at the live edge then the detail offers Retry`() async throws {
        // given
        let camera = try #require(snapshotCameras().first)
        let model = recordingPlayerFixture(
            camera: camera, startingAt: snapshotNow, startMode: .automatic, recordings: .failure(.unreachable)
        )

        // when
        await model.loadIfNeeded()
        try #require(model.state.isLive)
        try #require(model.state.slot == .failed)
        let view = NavigationStack {
            RecordingPlayerView(
                viewModel: model,
                cameras: [camera],
                makeViewModel: { camera, instant, mode in
                    recordingPlayerFixture(camera: camera, startingAt: instant, startMode: mode)
                },
                loadPreview: { _, _ in nil },
                onOpenExports: {}
            )
        }

        // then
        try await withCamerasTab(view) { window in
            // The camera slot is above the timeline. Only Retry has a saturated gradient here.
            let videoArea = window.bounds.insetBy(dx: 24, dy: 0)
                .divided(atDistance: window.bounds.height / 2, from: .minYEdge).slice
            let deadline = Date(timeIntervalSinceNow: 1)
            var visibleHeight = try visibleGradientHeight(in: window, within: videoArea)
            while visibleHeight < 16, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
                visibleHeight = try visibleGradientHeight(in: window, within: videoArea)
            }
            #expect(visibleHeight >= 16)
        }
    }

    @Test func `given playable footage when opening camera detail then its expanded play button fits above the home indicator`() async throws {
        // given
        let camera = try #require(snapshotCameras().first)
        let footage = RecordingSegment(
            range: TimeRange(start: snapshotNow.addingTimeInterval(-120), end: snapshotNow.addingTimeInterval(-1)),
            duration: 119
        )
        let model = recordingPlayerFixture(
            camera: camera, startingAt: snapshotNow, startMode: .automatic, recordings: .success([footage])
        )
        await model.loadIfNeeded()
        try #require(model.state.isPlayable)
        @Bindable var navigation = RecordingNavigation()
        let camerasTab = NavigationStack(path: $navigation.path) {
            Color.clear.navigationDestination(for: RecordingNavigation.Destination.self) { _ in
                RecordingPlayerView(
                    viewModel: model,
                    cameras: [camera],
                    makeViewModel: { camera, instant, mode in
                        recordingPlayerFixture(camera: camera, startingAt: instant, startMode: mode)
                    },
                    loadPreview: { _, _ in nil },
                    onOpenExports: {}
                )
            }
        }

        try await withCamerasTab(camerasTab) { window in
            // when
            navigation.path = [.recording]
            let deadline = Date(timeIntervalSinceNow: 1)
            var visibleHeight = 0
            while visibleHeight < 38, Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
                // Below the strip and zoom picker, only the play button has a saturated gradient.
                let transportArea = window.bounds.inset(by: window.safeAreaInsets).insetBy(dx: 24, dy: 0)
                    .divided(atDistance: 106, from: .maxYEdge).slice
                visibleHeight = try visibleGradientHeight(in: window, within: transportArea)
            }

            // then
            // Allow a few antialiased edge rows of the 44-point circle.
            #expect(visibleHeight >= 38)
        }
    }

    private func withCamerasTab(_ view: some View, check: (UIWindow) async throws -> Void) async throws {
        let host = UIHostingController(rootView: TabView {
            Tab("Cameras", systemImage: "video") { view }
            Tab("Events", systemImage: "bell") { Color.clear }
            Tab("Exports", systemImage: "film.stack") { Color.clear }
        }
        .snapshotEnvironment()
        .tint(.black))
        host.overrideUserInterfaceStyle = .light
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let originalWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        let wereAnimationsEnabled = UIView.areAnimationsEnabled
        UIView.setAnimationsEnabled(false)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            originalWindow?.makeKey()
            UIView.setAnimationsEnabled(wereAnimationsEnabled)
        }

        host.view.layoutIfNeeded()
        try await check(window)
    }

    private func screenImage(in window: UIWindow) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try #require(image.cgImage)
    }

    private func visibleGradientHeight(in window: UIWindow, within region: CGRect) throws -> Int {
        let image = try screenImage(in: window)
        let crop = try #require(image.cropping(to: region.integral))
        let context = try bitmap(drawing: crop)
        let pixels = try #require(context.data?.assumingMemoryBound(to: UInt8.self))

        var longestRun = 0
        var currentRun = 0
        for y in 0..<crop.height {
            var gradientPixels = 0
            for x in 0..<crop.width {
                let offset = y * context.bytesPerRow + x * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                if red > 65, blue > 150, blue - green > 60 {
                    gradientPixels += 1
                }
            }
            currentRun = gradientPixels >= 10 ? currentRun + 1 : 0
            longestRun = max(longestRun, currentRun)
        }
        return longestRun
    }

    private func green(at point: CGPoint, in image: CGImage) throws -> Int {
        let sample = CGRect(x: point.x.rounded(.down), y: point.y.rounded(.down), width: 1, height: 1)
        let pixel = try #require(image.cropping(to: sample))
        let context = try bitmap(drawing: pixel)
        let components = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
        return Int(components[1])
    }

    private func bitmap(drawing image: CGImage) throws -> CGContext {
        let context = try #require(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context
    }

    @Observable
    @MainActor
    fileprivate final class RecordingNavigation {
        enum Destination: Hashable {
            case recording
        }

        var path: [Destination] = []
    }

    @MainActor
    private final class PartialDisclosureScenario {
        let visibleHeight: CGFloat
        private(set) var frame: CGRect?

        init(visibleHeight: CGFloat) {
            self.visibleHeight = visibleHeight
        }

        var controls: some View {
            coloredControls(bottomInset: 0)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { self.frame = $0 }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .background(.white)
        }

        var bottomAnchoredControls: some View {
            GeometryReader { proxy in
                self.coloredControls(bottomInset: proxy.safeAreaInsets.bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { self.frame = $0 }
            .background { Color.white.ignoresSafeArea(.container, edges: .bottom) }
        }

        private func coloredControls(bottomInset: CGFloat) -> some View {
            let fullHeight: CGFloat = 140
            return Color(red: 1, green: 0, blue: 1)
                .frame(width: 80, height: fullHeight)
                .modifier(TimelineBottomControls(
                    visibleHeight: visibleHeight, disclosure: .expanded, fullHeight: fullHeight, bottomInset: bottomInset
                ))
        }
    }
}
#endif
