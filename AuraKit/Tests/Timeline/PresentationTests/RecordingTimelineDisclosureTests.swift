import CoreGraphics
import Testing

import CommonDesign
@testable import TimelinePresentation

struct RecordingTimelineDisclosureTests {
    @Test(arguments: [AuroraSheetEdge.bottom, .trailing])
    func `given the expanded timeline when dragging toward its edge then it collapses`(edge: AuroraSheetEdge) {
        // given
        var disclosure: RecordingTimelineDisclosure = .expanded
        let translation: CGSize = switch edge {
        case .bottom: CGSize(width: 0, height: 100)
        case .trailing: CGSize(width: 100, height: 0)
        }

        // when
        disclosure.applyDrag(translation, edge: edge)

        // then
        #expect(disclosure == .collapsed)
    }

    @Test(arguments: [AuroraSheetEdge.bottom, .trailing])
    func `given the collapsed timeline when dragging away from its edge then it expands`(edge: AuroraSheetEdge) {
        // given
        var disclosure: RecordingTimelineDisclosure = .collapsed
        let translation: CGSize = switch edge {
        case .bottom: CGSize(width: 0, height: -100)
        case .trailing: CGSize(width: -100, height: 0)
        }

        // when
        disclosure.applyDrag(translation, edge: edge)

        // then
        #expect(disclosure == .expanded)
    }

    @Test func `given the collapsed timeline when the device reserves bottom safe area then it adds no padding`() {
        // given
        let disclosure = RecordingTimelineDisclosure.collapsed

        // when
        let padding = disclosure.additionalBottomPadding(safeAreaInset: 34)

        // then
        #expect(padding == 0)
    }
}
