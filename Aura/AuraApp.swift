import SwiftUI
#if os(iOS)
import AVFoundation
#endif

import FeatureFlagsPresentation

@main
struct AuraApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var composition = AppComposition()

    init() {
        #if os(iOS)
        // .playback keeps live audio going in the background and enables Picture in Picture.
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView(composition: composition)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            composition.featureFlags.setActive(phase == .active)
        }
    }
}
