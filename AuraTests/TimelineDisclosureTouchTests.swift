#if os(iOS)
import SwiftUI
import Testing
import UIKit

import CommonDesign
@testable import TimelinePresentation

@Suite(.serialized)
@MainActor
struct TimelineDisclosureTouchTests {
    @Test func `given blank space on the timeline sheet when hit testing then the sheet claims it`() async throws {
        // given
        let scenario = Scenario()
        try await scenario.withWindow { window in
            let outside = scenario.grid.convert(CGPoint(x: 8, y: 8), to: window)
            try #require(window.hitTest(outside, with: nil) === scenario.grid)
            let blankSheet = scenario.grid.convert(
                CGPoint(x: scenario.grid.bounds.midX, y: scenario.grid.bounds.midY + 36), to: window
            )

            // when
            let target = try #require(window.hitTest(blankSheet, with: nil))

            // then
            #expect(target !== scenario.grid)
        }
    }

    @Test func `given a timeline control when hit testing then the control keeps the touch`() async throws {
        // given
        let scenario = Scenario()
        try await scenario.withWindow { window in
            let controlCenter = scenario.control.convert(
                CGPoint(x: scenario.control.bounds.midX, y: scenario.control.bounds.midY), to: window
            )

            // when
            let target = window.hitTest(controlCenter, with: nil)

            // then
            #expect(target === scenario.control)
        }
    }

    @Test func `given sheet glass extending below the timeline controls when hit testing then the sheet claims it`() async throws {
        // given
        let glassOnly = Scenario(layout: .bottomInset(registersBackgroundDrag: false))
        try await glassOnly.withWindow { window in
            let point = try glassOnly.exposedGlassPoint(in: window)
            try #require(window.hitTest(point, with: nil) === glassOnly.grid)
        }
        let scenario = Scenario(layout: .bottomInset(registersBackgroundDrag: true))

        try await scenario.withWindow { window in
            // when
            let point = try scenario.exposedGlassPoint(in: window)
            let target = try #require(window.hitTest(point, with: nil))

            // then
            #expect(target !== scenario.grid)
        }
    }

    @MainActor
    private struct Scenario {
        enum Layout {
            case inline
            case bottomInset(registersBackgroundDrag: Bool)
        }

        let grid = UIView()
        let control = UIControl()
        var layout: Layout = .inline

        func withWindow(check: (UIWindow) throws -> Void) async throws {
            let host = UIHostingController(rootView: content)
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let originalWindow = scene.keyWindow
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.makeKeyAndVisible()
            defer {
                window.isHidden = true
                window.rootViewController = nil
                originalWindow?.makeKey()
            }
            host.view.layoutIfNeeded()
            let deadline = Date(timeIntervalSinceNow: 1)
            while (grid.bounds.isEmpty || control.bounds.isEmpty), Date.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            try #require(!grid.bounds.isEmpty && !control.bounds.isEmpty)
            try check(window)
        }

        func exposedGlassPoint(in window: UIWindow) throws -> CGPoint {
            let foregroundBottom = control.convert(control.bounds, to: window).maxY
            let point = CGPoint(x: window.bounds.minX + 24, y: foregroundBottom + 12)
            try #require(point.y < window.bounds.maxY - window.safeAreaInsets.bottom)
            try #require(grid.bounds.contains(window.convert(point, to: grid)))
            return point
        }

        @ViewBuilder private var content: some View {
            switch layout {
            case .inline:
                Sheet(grid: grid, control: control)
            case .bottomInset(let registersBackgroundDrag):
                BottomInsetSheet(grid: grid, control: control, registersBackgroundDrag: registersBackgroundDrag)
            }
        }
    }

    private struct Sheet: View {
        let grid: UIView
        let control: UIControl
        @State private var disclosure: RecordingTimelineDisclosure = .expanded
        @GestureState private var drag: CGSize?

        var body: some View {
            ZStack {
                NativeTarget(view: grid)
                    .frame(width: 280, height: 200)
                VStack {
                    NativeTarget(view: control)
                        .frame(width: 48, height: 32)
                    Spacer(minLength: 0)
                }
                .frame(width: 220, height: 140)
                .modifier(TimelineDisclosureBackgroundDrag(
                    edge: .bottom, controlsExtent: 140, disclosure: $disclosure, drag: $drag
                ))
            }
        }
    }

    private struct BottomInsetSheet: View {
        let grid: UIView
        let control: UIControl
        let registersBackgroundDrag: Bool
        @State private var disclosure: RecordingTimelineDisclosure = .expanded
        @GestureState private var drag: CGSize?

        var body: some View {
            ZStack {
                NativeTarget(view: grid)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Spacer(minLength: 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .bottom) {
                        Group {
                            if registersBackgroundDrag {
                                foreground.modifier(TimelineDisclosureBackgroundDrag(
                                    edge: .bottom, controlsExtent: 140, disclosure: $disclosure, drag: $drag
                                ))
                            } else {
                                foreground
                            }
                        }
                    }
                    .safeAreaPadding(.bottom, 50)
            }
        }

        private var foreground: some View {
            NativeTarget(view: control)
                .frame(width: 48, height: 32)
                .frame(maxWidth: .infinity)
                .frame(height: 140, alignment: .bottom)
        }
    }

    private struct NativeTarget: UIViewRepresentable {
        let view: UIView

        func makeUIView(context: Context) -> UIView { view }
        func updateUIView(_ uiView: UIView, context: Context) {}
    }
}
#endif
