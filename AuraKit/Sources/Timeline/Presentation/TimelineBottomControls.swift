import SwiftUI

struct TimelineBottomControls: ViewModifier {
    let visibleHeight: CGFloat?
    let disclosure: RecordingTimelineDisclosure
    var fullHeight: CGFloat? = nil
    var bottomInset: CGFloat = 0

    private static let fadeHeight: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .frame(height: visibleHeight, alignment: .top)
            .mask(alignment: .top) {
                GeometryReader { proxy in
                    // Keep the layout above system chrome at rest. During retraction the
                    // content can travel through the inset before fading out at the screen edge.
                    let visibleHeight = proxy.size.height + bottomInset
                    let hiddenHeight = max(0, (fullHeight ?? proxy.size.height) - visibleHeight)
                    let collapseFadeDistance = max(1, min(Self.fadeHeight, bottomInset))
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: min(Self.fadeHeight, visibleHeight, hiddenHeight))
                    }
                    .frame(height: visibleHeight)
                    // The inset stays covered while the final part of the panel dissolves.
                    .opacity(bottomInset > 0 ? min(1, proxy.size.height / collapseFadeDistance) : 1)
                }
            }
            .contentShape(.rect)
            .allowsHitTesting(disclosure == .expanded)
            .accessibilityHidden(disclosure == .collapsed)
    }
}
