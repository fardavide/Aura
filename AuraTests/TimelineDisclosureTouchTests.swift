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

    @MainActor
    private struct Scenario {
        let grid = UIView()
        let control = UIControl()

        func withWindow(check: (UIWindow) throws -> Void) async throws {
            let host = UIHostingController(rootView: Sheet(grid: grid, control: control))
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

    private struct NativeTarget: UIViewRepresentable {
        let view: UIView

        func makeUIView(context: Context) -> UIView { view }
        func updateUIView(_ uiView: UIView, context: Context) {}
    }
}
#endif
