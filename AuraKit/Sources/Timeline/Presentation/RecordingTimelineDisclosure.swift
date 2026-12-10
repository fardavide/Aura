import CoreGraphics

import CommonDesign

enum RecordingTimelineDisclosure {
    case expanded
    case collapsed

    func visibleControlsExtent(fullExtent: CGFloat, translation: CGSize?, edge: AuroraSheetEdge) -> CGFloat {
        let startingExtent = self == .expanded ? fullExtent : 0
        return min(fullExtent, max(0, startingExtent - distanceAlongEdge(translation ?? .zero, edge: edge)))
    }

    mutating func settleDrag(_ translation: CGSize, predicted: CGSize, fullExtent: CGFloat, edge: AuroraSheetEdge) {
        guard fullExtent > 0, distanceAlongEdge(translation, edge: edge) != 0 else { return }
        let projectedExtent = visibleControlsExtent(fullExtent: fullExtent, translation: predicted, edge: edge)
        self = projectedExtent >= fullExtent / 2 ? .expanded : .collapsed
    }

    private func distanceAlongEdge(_ translation: CGSize, edge: AuroraSheetEdge) -> CGFloat {
        let (along, across) = switch edge {
        case .bottom: (translation.height, translation.width)
        case .trailing: (translation.width, translation.height)
        }
        return abs(along) > abs(across) ? along : 0
    }
}
