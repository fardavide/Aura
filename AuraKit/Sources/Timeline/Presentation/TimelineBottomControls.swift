import SwiftUI

struct TimelineBottomControls: ViewModifier {
    let visibleHeight: CGFloat?
    let disclosure: RecordingTimelineDisclosure
    var fullHeight: CGFloat? = nil

    private static let fadeHeight: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .frame(height: visibleHeight, alignment: .top)
            .mask(alignment: .top) {
                GeometryReader { proxy in
                    let hiddenHeight = max(0, (fullHeight ?? proxy.size.height) - proxy.size.height)
                    VStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: min(Self.fadeHeight, proxy.size.height, hiddenHeight))
                    }
                }
            }
            .contentShape(.rect)
            .allowsHitTesting(disclosure == .expanded)
            .accessibilityHidden(disclosure == .collapsed)
    }
}
