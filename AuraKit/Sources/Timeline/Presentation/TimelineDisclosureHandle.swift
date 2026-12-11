import SwiftUI

import CommonDesign

struct TimelineDisclosureHandle: View {
    let edge: AuroraSheetEdge
    let controlsExtent: CGFloat
    let identifier: String
    @Binding var disclosure: RecordingTimelineDisclosure
    let drag: GestureState<CGSize?>

    @Environment(\.layoutDirection) private var layoutDirection

    static let size: CGFloat = 44
    static let bottomHeight: CGFloat = 26

    var body: some View {
        Button {
            disclosure = disclosure == .expanded ? .collapsed : .expanded
        } label: {
            Capsule()
                .fill(.auroraGrabber)
                .frame(width: edge == .bottom ? 36 : 5, height: edge == .bottom ? 5 : 32)
                .frame(width: edge == .bottom ? 60 : Self.size, height: edge == .bottom ? Self.size : 64)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(disclosure == .expanded ? "Hide timeline controls" : "Show timeline controls")
        .accessibilityIdentifier(identifier)
        // The grip moves with the pointer. A local coordinate space would measure from its moving origin.
        .highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating(drag) { value, translation, transaction in
                transaction.animation = nil
                translation = oriented(value.translation)
            }
            .onEnded { value in
                disclosure.settleDrag(
                    oriented(value.translation), predicted: oriented(value.predictedEndTranslation),
                    fullExtent: controlsExtent, edge: edge
                )
            }
        )
        // The touch target extends above and below the visible strip.
        .frame(height: edge == .bottom ? Self.bottomHeight : nil)
    }

    private func oriented(_ translation: CGSize) -> CGSize {
        CGSize(width: layoutDirection == .rightToLeft ? -translation.width : translation.width, height: translation.height)
    }
}

struct TimelineDisclosureMotion: ViewModifier {
    let disclosure: RecordingTimelineDisclosure
    let translation: CGSize?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .animation(Self.settleAnimation(reduceMotion: reduceMotion, translation: nil), value: disclosure)
            .animation(Self.settleAnimation(reduceMotion: reduceMotion, translation: translation), value: translation)
    }

    static func settleAnimation(reduceMotion: Bool, translation: CGSize?) -> Animation? {
        // A held handle follows the pointer directly. The end of the drag can animate even
        // when it returns to the same detent.
        reduceMotion || translation != nil ? nil : .default
    }
}
