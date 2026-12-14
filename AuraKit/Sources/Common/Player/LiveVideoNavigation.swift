import SwiftUI
#if os(iOS)
import AVFoundation
import Observation
import UIKit
#endif

/// A tile's video bounds, measured in the window where the navigation animation runs.
@MainActor
package final class LivePreviewAnchor {
    #if os(iOS)
    fileprivate weak var view: UIView?
    #endif

    package init() {}
}

#if os(iOS)
/// Keeps the visible picture in the window while navigation replaces its hosts.
@MainActor
@Observable
final class LiveVideoNavigation {
    private(set) var isMovingStill = false
    @ObservationIgnored private let layer: AVPlayerLayer
    @ObservationIgnored private weak var host: PlayerLayerHostView?
    @ObservationIgnored private var previewPlacement: Placement?
    @ObservationIgnored private var openingImage: UIImage?
    @ObservationIgnored private var flight: Flight?
    @ObservationIgnored private var expiration: Task<Void, Never>?

    init(layer: AVPlayerLayer) {
        self.layer = layer
    }

    isolated deinit {
        expiration?.cancel()
        flight?.stage.removeFromSuperview()
    }

    func beginOpening() -> Bool {
        guard let host, host.presentation == .preview, let flight = liftVideo(from: host) else { return false }
        previewPlacement = flight.originPlacement
        return true
    }

    func beginOpening(still data: Data, from anchor: LivePreviewAnchor, cornerRadius: CGFloat) {
        guard let view = anchor.view, let window = view.window, let image = UIImage(data: data),
              let placement = Placement(view: view, cornerRadius: cornerRadius) else { return }
        let moving = lift(from: host, in: window, placement: placement, presentation: .preview, still: image)
        if moving != nil {
            previewPlacement = placement
            openingImage = image
        }
    }

    func coordinateOpening(with coordinator: any UIViewControllerTransitionCoordinator) {
        guard let flight, flight.originPresentation == .preview else { return }
        flight.coordinator = coordinator
    }

    func beginClosing(with coordinator: any UIViewControllerTransitionCoordinator) {
        guard let host, host.presentation == .detail, let previewPlacement,
              let window = host.window, window.bounds == previewPlacement.windowBounds else { return }

        let moving: Flight?
        if let video = liftVideo(from: host) {
            moving = video
        } else if let openingImage, let placement = Placement(view: host, cornerRadius: host.cornerRadius) {
            moving = lift(from: host, in: window, placement: placement, presentation: .detail, still: openingImage)
        } else {
            moving = nil
        }

        if let moving { animate(moving, to: previewPlacement, alongside: coordinator) }
    }

    func mount(_ newHost: PlayerLayerHostView) {
        guard let flight else {
            host = newHost
            newHost.attachVideoLayer()
            return
        }
        guard newHost.presentation != flight.originPresentation, newHost.window === flight.stage.window else { return }
        flight.destination = newHost
        if flight.movesStill { newHost.attachVideoLayer() }
        if flight.finished {
            dock(flight, in: newHost)
        } else if !flight.animating {
            // SwiftUI can install this host during a transaction with animations disabled.
            // Wait until layout returns, and coordinate with the navigation animation if present.
            Task { [weak self, weak flight, weak newHost] in
                guard let self, let flight, self.flight === flight, !flight.animating, let newHost,
                      let placement = Placement(view: newHost, cornerRadius: newHost.cornerRadius, atRest: true) else { return }
                let coordinator = flight.coordinator ?? newHost.enclosingNavigationController?.transitionCoordinator
                self.animate(flight, to: placement, alongside: coordinator)
            }
        }
    }

    func cancel() {
        openingImage = nil
        previewPlacement = nil
        guard let flight else { return }
        dock(flight, in: flight.destination ?? flight.origin)
    }

    func discardOpeningStill() {
        openingImage = nil
    }

    private func liftVideo(from source: PlayerLayerHostView) -> Flight? {
        guard layer.superlayer === source.layer, layer.isReadyForDisplay, source.showsPicture,
              let window = source.window, let placement = Placement(view: source, cornerRadius: source.cornerRadius) else { return nil }
        return lift(from: source, in: window, placement: placement, presentation: source.presentation, still: nil)
    }

    private func lift(
        from source: PlayerLayerHostView?,
        in window: UIWindow,
        placement: Placement,
        presentation: LivePlayerView.Presentation,
        still: UIImage?
    ) -> Flight? {
        guard flight == nil else { return nil }
        let stage = UIView(frame: placement.frame)
        stage.isUserInteractionEnabled = false
        stage.accessibilityElementsHidden = true
        stage.clipsToBounds = true
        stage.layer.cornerRadius = placement.cornerRadius
        stage.layer.zPosition = 1
        let lifting = Flight(
            origin: source, originPresentation: presentation, originPlacement: placement, stage: stage, movesStill: still != nil
        )
        flight = lifting
        isMovingStill = lifting.movesStill
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.addSubview(stage)
        if let still {
            let image = UIImageView(image: still)
            image.contentMode = .scaleAspectFill
            image.frame = stage.bounds
            stage.addSubview(image)
        } else {
            stage.layer.addSublayer(layer)
            layer.frame = stage.bounds
        }
        CATransaction.commit()
        expireIfHostIsMissing(lifting)
        return lifting
    }

    private func expireIfHostIsMissing(_ flight: Flight) {
        expiration?.cancel()
        expiration = Task { [weak self, weak flight] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self, let flight, self.flight === flight else { return }
            self.dock(flight, in: flight.destination ?? flight.origin)
        }
    }

    private func animate(
        _ flight: Flight,
        to placement: Placement,
        alongside coordinator: (any UIViewControllerTransitionCoordinator)?
    ) {
        expiration?.cancel()
        expiration = nil
        flight.animating = true
        if flight.originPresentation == .detail, let coordinator,
           coordinator.animateAlongsideTransition(in: flight.stage, animation: { [weak self] _ in
            self?.position(flight, at: placement)
        }, completion: { [weak self] context in
            self?.complete(flight, cancelled: context.isCancelled)
        }) { return }
        // A separate animation runs even when SwiftUI mounted the destination with motion
        // disabled for that layout pass. The video layer stays the same size within this view.
        let duration = coordinator?.transitionDuration ?? 0.35
        let animator = UIViewPropertyAnimator(duration: duration, curve: .easeInOut) { [weak self, weak flight] in
            guard let flight else { return }
            self?.position(flight, at: placement)
        }
        animator.addCompletion { [weak self, weak flight] _ in
            guard let flight else { return }
            self?.complete(flight, cancelled: false)
        }
        animator.startAnimation()
    }

    private func position(_ flight: Flight, at placement: Placement) {
        guard self.flight === flight else { return }
        let source = flight.originPlacement.frame
        let destination = placement.frame
        let horizontalScale = destination.width / source.width
        let verticalScale = destination.height / source.height
        flight.stage.transform = CGAffineTransform(
            translationX: destination.midX - source.midX,
            y: destination.midY - source.midY
        ).scaledBy(x: horizontalScale, y: verticalScale)
        flight.stage.layer.cornerRadius = placement.cornerRadius / max(horizontalScale, verticalScale)
    }

    private func complete(_ flight: Flight, cancelled: Bool) {
        guard self.flight === flight else { return }
        if cancelled {
            dock(flight, in: flight.origin)
        } else if let destination = flight.destination {
            dock(flight, in: destination)
        } else {
            flight.finished = true
            expireIfHostIsMissing(flight)
        }
    }

    private func dock(_ flight: Flight, in destination: PlayerLayerHostView?) {
        expiration?.cancel()
        expiration = nil
        self.flight = nil
        isMovingStill = false
        if let destination, destination.window != nil {
            host = destination
            destination.attachVideoLayer()
        } else if !flight.movesStill {
            layer.removeFromSuperlayer()
            host = nil
        }
        flight.stage.removeFromSuperview()
    }

    private struct Placement {
        let frame: CGRect
        let cornerRadius: CGFloat
        let windowBounds: CGRect

        @MainActor init?(view: UIView, cornerRadius: CGFloat, atRest: Bool = false) {
            guard let window = view.window, !view.bounds.isEmpty else { return nil }
            let currentFrame = view.convert(view.bounds, to: window)
            if atRest, let navigation = view.enclosingNavigationController,
               let arriving = navigation.transitionCoordinator?.view(forKey: .to) {
                // The destination may lay out while the standard push still puts it offscreen.
                // The window's video layer needs the slot in the destination's resting position.
                let incomingFrame = arriving.convert(arriving.bounds, to: window)
                let navigationFrame = navigation.view.convert(navigation.view.bounds, to: window)
                frame = currentFrame.offsetBy(dx: navigationFrame.minX - incomingFrame.minX, dy: 0)
            } else {
                frame = currentFrame
            }
            self.cornerRadius = cornerRadius
            windowBounds = window.bounds
        }
    }

    private final class Flight {
        weak var origin: PlayerLayerHostView?
        weak var destination: PlayerLayerHostView?
        weak var coordinator: (any UIViewControllerTransitionCoordinator)?
        let originPresentation: LivePlayerView.Presentation
        let originPlacement: Placement
        let stage: UIView
        let movesStill: Bool
        var animating = false
        var finished = false

        @MainActor init(
            origin: PlayerLayerHostView?, originPresentation: LivePlayerView.Presentation,
            originPlacement: Placement, stage: UIView, movesStill: Bool
        ) {
            self.origin = origin
            self.originPresentation = originPresentation
            self.originPlacement = originPlacement
            self.stage = stage
            self.movesStill = movesStill
        }
    }
}

private extension UIView {
    var enclosingNavigationController: UINavigationController? {
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController, let navigation = controller.navigationController {
                return navigation
            }
            responder = current.next
        }
        return nil
    }
}

private struct LiveVideoNavigationObserver: UIViewControllerRepresentable {
    let playback: LivePlayerModel

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.playback = playback
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.playback = playback
    }

    final class Controller: UIViewController {
        weak var playback: LivePlayerModel?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            if animated, let transitionCoordinator {
                playback?.inlineNavigation.coordinateOpening(with: transitionCoordinator)
            }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard animated, let playback, playback.state != .failed, !playback.isPictureInPictureInProgress,
                  let coordinator = transitionCoordinator,
                  let leaving = coordinator.viewController(forKey: .from),
                  let arriving = coordinator.viewController(forKey: .to),
                  leaving.isMovingFromParent || arriving === navigationController?.viewControllers.first else { return }
            playback.inlineNavigation.beginClosing(with: coordinator)
        }
    }
}

private struct LivePreviewAnchorView: UIViewRepresentable {
    let anchor: LivePreviewAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
}
#endif

extension View {
    @ViewBuilder package func livePreviewAnchor(_ anchor: LivePreviewAnchor) -> some View {
        #if os(iOS)
        background { LivePreviewAnchorView(anchor: anchor).allowsHitTesting(false) }
        #else
        self
        #endif
    }

    @ViewBuilder package func liveVideoNavigation(_ playback: LivePlayerModel) -> some View {
        #if os(iOS)
        background { LiveVideoNavigationObserver(playback: playback).allowsHitTesting(false) }
        #else
        self
        #endif
    }
}
