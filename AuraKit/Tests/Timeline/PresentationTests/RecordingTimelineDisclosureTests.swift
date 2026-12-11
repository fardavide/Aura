import CoreGraphics
import Testing

import CommonDesign
@testable import TimelinePresentation

struct RecordingTimelineDisclosureTests {
    @Test @MainActor func `given Reduce Motion when the timeline settles then it does not animate`() {
        #expect(TimelineDisclosureMotion.settleAnimation(reduceMotion: true, translation: nil) == nil)
    }

    @Test(arguments: [AuroraSheetEdge.bottom, .trailing])
    func `given an expanded timeline when dragging partway toward the edge then its visible controls move by the drag distance`(edge: AuroraSheetEdge) {
        // given
        let disclosure: RecordingTimelineDisclosure = .expanded
        let translation: CGSize = switch edge {
        case .bottom: CGSize(width: 0, height: 36)
        case .trailing: CGSize(width: 36, height: 0)
        }

        // when
        let visible = disclosure.visibleControlsExtent(fullExtent: 160, translation: translation, edge: edge)

        // then
        #expect(visible == 124)
    }

    @Test(arguments: [AuroraSheetEdge.bottom, .trailing])
    func `given the expanded timeline when dragging toward its edge then it collapses`(edge: AuroraSheetEdge) {
        // given
        var disclosure: RecordingTimelineDisclosure = .expanded
        let translation: CGSize = switch edge {
        case .bottom: CGSize(width: 0, height: 100)
        case .trailing: CGSize(width: 100, height: 0)
        }

        // when
        disclosure.settleDrag(translation, predicted: translation, fullExtent: 160, edge: edge)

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
        disclosure.settleDrag(translation, predicted: translation, fullExtent: 160, edge: edge)

        // then
        #expect(disclosure == .expanded)
    }

    @Test func `given the collapsed timeline when it is at rest then it shows none of the controls`() {
        // given
        let disclosure = RecordingTimelineDisclosure.collapsed

        // when
        let visible = disclosure.visibleControlsExtent(fullExtent: 160, translation: .zero, edge: .bottom)

        // then
        #expect(visible == 0)
    }
}
