import AVFoundation
import SwiftUI

import CommonDesign
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The live detail's inline video surface, with Picture in Picture attached to the visible layer.
public struct LiveVideoSurface: View {
    private let model: LivePlayerModel
    private let cornerRadius: CGFloat
    private let openingStill: Image?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasDisplayedVideo = false

    public init(model: LivePlayerModel, cornerRadius: CGFloat = 0, openingStill: Image? = nil) {
        self.model = model
        self.cornerRadius = cornerRadius
        self.openingStill = openingStill
    }

    public var body: some View {
        let showsStill = openingStill != nil && (!hasDisplayedVideo || model.isMovingOpeningStill)
        let onFirstFrame: (@MainActor @Sendable () -> Void)? = if openingStill == nil {
            nil
        } else {
            { @MainActor in hasDisplayedVideo = true }
        }
        LivePlayerView(model: model, cornerRadius: cornerRadius, onFirstFrame: onFirstFrame)
            .id(ObjectIdentifier(model))
            .overlay {
                if showsStill, let openingStill {
                    Color.auroraBase
                        .overlay { openingStill.resizable().scaledToFill() }
                        .clipped()
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .auroraSlotCrossfade, value: showsStill)
            .opacity(model.isMovingOpeningStill ? 0 : 1)
    }
}

/// Renders the live video and nothing else — a bare `AVPlayerLayer`, no transport controls and no
/// built-in gestures. This is the one view placed inside `ZoomableContainer`, so the zoom's
/// `scaleEffect` scales only the video pixels; the overlay controls are siblings that never scale.
/// PiP is wired to the layer via the shared `LivePlayerModel`.
struct LivePlayerView {
    enum Presentation: Equatable {
        case detail
        case preview
    }

    let model: LivePlayerModel
    var presentation: Presentation = .detail
    var cornerRadius: CGFloat = 0
    var showsPicture = true
    var onFirstFrame: (@MainActor @Sendable () -> Void)?

    @MainActor private func observeFirstFrame(in layer: AVPlayerLayer) -> NSKeyValueObservation? {
        guard let onFirstFrame else { return nil }
        return layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { _, change in
            guard change.newValue == true else { return }
            Task { @MainActor in onFirstFrame() }
        }
    }

    @MainActor private func configure(_ layer: AVPlayerLayer) {
        if layer.player !== model.player { layer.player = model.player }
        switch presentation {
        case .detail:
            layer.videoGravity = .resizeAspect
            model.attach(playerLayer: layer)
        case .preview:
            layer.videoGravity = .resizeAspectFill
        }
    }
}

#if os(iOS)
extension LivePlayerView: UIViewRepresentable {
    func makeUIView(context: Context) -> PlayerLayerHostView {
        let playerLayer = model.layerForInlinePlayback()
        let navigation = model.isPictureInPictureInProgress ? nil : model.inlineNavigation
        let view = PlayerLayerHostView(
            playerLayer: playerLayer, presentation: presentation, cornerRadius: cornerRadius, navigation: navigation,
            configure: { configure(playerLayer) }
        )
        view.showsPicture = showsPicture
        view.firstFrameObservation = observeFirstFrame(in: playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerHostView, context: Context) { view.showsPicture = showsPicture }
}

/// A separate video layer can move to the next host with its decoded frame still attached.
final class PlayerLayerHostView: UIView {
    let presentation: LivePlayerView.Presentation
    let cornerRadius: CGFloat
    var showsPicture = true
    var firstFrameObservation: NSKeyValueObservation?
    private let playerLayer: AVPlayerLayer
    private let navigation: LiveVideoNavigation?
    private let configure: @MainActor () -> Void
    private var registered = false

    init(
        playerLayer: AVPlayerLayer,
        presentation: LivePlayerView.Presentation,
        cornerRadius: CGFloat,
        navigation: LiveVideoNavigation?,
        configure: @escaping @MainActor () -> Void
    ) {
        self.playerLayer = playerLayer
        self.presentation = presentation
        self.cornerRadius = cornerRadius
        self.navigation = navigation
        self.configure = configure
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        preconditionFailure("PlayerLayerHostView is created in code, never from a coder")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        registerWhenVisible()
        guard playerLayer.superlayer === layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { registered = false }
        registerWhenVisible()
    }

    func attachVideoLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        configure()
        layer.addSublayer(playerLayer)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    private func registerWhenVisible() {
        guard !registered, window != nil, !bounds.isEmpty else { return }
        registered = true
        if let navigation { navigation.mount(self) }
        else { attachVideoLayer() }
    }
}
#elseif os(macOS)
extension LivePlayerView: NSViewRepresentable {
    func makeNSView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        configure(view.playerLayer)
        view.firstFrameObservation = observeFirstFrame(in: view.playerLayer)
        return view
    }

    func updateNSView(_ view: PlayerLayerHostView, context: Context) {}
}

/// An `NSView` whose backing layer is an `AVPlayerLayer` (via `makeBackingLayer`), so it resizes
/// with the view for free — the AppKit mirror of iOS's `layerClass` override.
final class PlayerLayerHostView: NSView {
    var firstFrameObservation: NSKeyValueObservation?
    var playerLayer: AVPlayerLayer {
        guard let playerLayer = layer as? AVPlayerLayer else {
            preconditionFailure("the backing layer is an AVPlayerLayer")
        }
        return playerLayer
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        preconditionFailure("PlayerLayerHostView is created in code, never from a coder")
    }

    override func makeBackingLayer() -> CALayer { AVPlayerLayer() }
}
#endif
