import CoreGraphics

import CommonDesign

enum RecordingTimelineDisclosure {
    case expanded
    case collapsed

    func additionalBottomPadding(safeAreaInset: CGFloat) -> CGFloat {
        // The collapsed grip already sits above the system's bottom safe area.
        self == .expanded ? safeAreaInset : 0
    }

    mutating func applyDrag(_ translation: CGSize, edge: AuroraSheetEdge) {
        let (along, across) = switch edge {
        case .bottom: (translation.height, translation.width)
        case .trailing: (translation.width, translation.height)
        }
        guard abs(along) >= 24, abs(along) > abs(across) else { return }
        self = along > 0 ? .collapsed : .expanded
    }
}
