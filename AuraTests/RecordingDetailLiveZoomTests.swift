#if os(iOS)
import SwiftUI
import Testing
import UIKit

import CommonPlayer

@testable import TimelinePresentation

@Suite(.serialized)
@MainActor
struct RecordingDetailLiveZoomTests {
    @Test func `given live footage grows past the camera card then the outside footage blurs and the center stays sharp`() async throws {
        // given
        let scenario = Scenario()
        let host = UIHostingController(rootView: scenario.sut)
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

        // when
        host.view.layoutIfNeeded()
        let deadline = Date(timeIntervalSinceNow: 1)
        while scenario.frame == nil, Date.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let frame = try #require(scenario.frame)
        let image = try screenImage(in: window)

        // then
        // The same stripes run through both rows. At 2× the picture extends to y = 210,
        // while the resting card ends at y = 160. Sample the middle of adjacent stripes.
        let darkStripe = frame.midX - 20
        let lightStripe = frame.midX - 12
        let insideDark = try brightness(at: CGPoint(x: darkStripe, y: frame.minY + 110), in: image)
        let insideLight = try brightness(at: CGPoint(x: lightStripe, y: frame.minY + 110), in: image)
        let outsideDark = try brightness(at: CGPoint(x: darkStripe, y: frame.minY + 182), in: image)
        let outsideLight = try brightness(at: CGPoint(x: lightStripe, y: frame.minY + 182), in: image)
        #expect(insideLight - insideDark > 220)
        #expect(abs(outsideLight - outsideDark) < 70)
        #expect(outsideDark > 55 && outsideLight < 235)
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

    private func brightness(at point: CGPoint, in image: CGImage) throws -> Int {
        let pixel = try #require(image.cropping(to: CGRect(origin: point, size: CGSize(width: 1, height: 1))))
        let context = try #require(CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ))
        context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Int(try #require(context.data?.load(as: UInt8.self)))
    }

    private final class Scenario {
        private(set) var frame: CGRect?

        var sut: some View {
            let restingSize = CGSize(width: 120, height: 100)
            let topInset: CGFloat = 60
            let transform = ZoomTransform.standard().magnified(by: 2, anchor: .center, viewport: restingSize)
            let video = Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                for x in stride(from: 0, to: Int(size.width), by: 8) {
                    context.fill(
                        Path(CGRect(x: CGFloat(x), y: 0, width: 4, height: size.height)), with: .color(.black)
                    )
                }
            }

            return video
                .frame(width: restingSize.width, height: restingSize.height)
                .scaleEffect(transform.scale)
                .offset(transform.offset)
                .offset(y: topInset)
                .frame(width: 260, height: 240, alignment: .top)
                .modifier(RecordingDetailLiveZoomBlur(
                    restingSize: restingSize,
                    alignment: .top,
                    topInset: topInset,
                    cornerRadius: 0,
                    transform: transform
                ))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { self.frame = $0 }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.ignoresSafeArea())
        }
    }
}
#endif
