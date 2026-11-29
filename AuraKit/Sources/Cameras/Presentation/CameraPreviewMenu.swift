import SwiftUI

import CommonDesign
import SettingsDomain

struct CameraPreviewMenu: View {
    let selection: CameraPreviewMode
    let select: (CameraPreviewMode) -> Void

    var body: some View {
        Menu {
            ForEach(CameraPreviewMode.allCases, id: \.self) { mode in
                Button {
                    select(mode)
                } label: {
                    if mode == selection {
                        Label(mode.menuTitle, systemImage: "checkmark")
                    } else {
                        Text(mode.menuTitle)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(selection.chipTitle)
                Image(systemName: "chevron.down")
            }
            .auroraText(.captionEmphasis)
            .foregroundStyle(.auroraTextPrimary)
            .fixedSize()
            .auroraChip()
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Camera previews")
        .accessibilityValue(selection.menuTitle)
    }
}

private extension CameraPreviewMode {
    var menuTitle: String {
        switch self {
        case .automatic: "Auto"
        case .everyTwoSeconds: "Every 2 seconds"
        case .everySecond: "Every second"
        case .live: "Live"
        }
    }

    var chipTitle: String {
        switch self {
        case .automatic: "Auto"
        case .everyTwoSeconds: "2 s"
        case .everySecond: "1 s"
        case .live: "Live"
        }
    }
}
