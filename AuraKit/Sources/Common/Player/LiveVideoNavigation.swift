import SwiftUI

#if os(iOS)
import AVFoundation
import UIKit

/// Keeps the decoded surface in the window while the navigation stack replaces its hosts.
@MainActor
final class LiveVideoNavigation {
    private let layer: AVPlayerLayer
    private weak var host: PlayerLayerHostView?
    private var previewPlacement: Placement?
    private var flight: Flight?
    private var expiration: Task<Void, Never>?

    init(layer: AVPlayerLayer) {
        self.layer = layer
    }

    isolated deinit {
        expiration?.cancel()
        flight?.stage.removeFromSuperview()
    }

    func beginOpening() {
        guard let host, host.presentation == .preview, let flight = lift(from: host) else { return }
        previewPlacement = flight.originPlacement
    }

    func coordinateOpening(with coordinator: any UIViewControllerTransitionCoordinator) {
        guard let flight, flight.originPresentation == .preview else { return }
        flight.coordinator = coordinator
    }

    func beginClosing(with coordinator: any UIViewControllerTransitionCoordinator) {
        guard let host, host.presentation == .detail, let previewPlacement,
              host.window?.bounds == previewPlacement.windowBounds,
              let flight = lift(from: host) else { return }

        animate(flight, to: previewPlacement, alongside: coordinator)
    }

    func mount(_ newHost: PlayerLayerHostView) {
        guard let flight else {
            host = newHost
            newHost.attachVideoLayer()
            return
        }
        guard newHost.presentation != flight.originPresentation, newHost.window === flight.stage.window else { return }
        flight.destination = newHost
        if flight.finished {
            dock(flight, in: newHost)
        } else if !flight.animating {
            // SwiftUI can install this host during a transaction with animations disabled.
            // Wait until layout returns, and coordinate with the navigation animation if present.
            Task { [weak self, weak flight, weak newHost] in
                guard let self, let flight, self.flight === flight, !flight.animating,
                      let newHost, let placement = Placement(host: newHost, atRest: true) else { return }
                let coordinator = flight.coordinator ?? newHost.enclosingNavigationController?.transitionCoordinator
                self.animate(flight, to: placement, alongside: coordinator)
            }
        }
    }

    func cancel() {
        guard let flight else { return }
        dock(flight, in: flight.destination ?? flight.origin)
    }

    private func lift(from source: PlayerLayerHostView) -> Flight? {
        guard flight == nil, layer.superlayer === source.layer, layer.isReadyForDisplay,
              let window = source.window, let placement = Placement(host: source) else { return nil }
        let stage = UIView(frame: placement.frame)
        stage.isUserInteractionEnabled = false
        stage.accessibilityElementsHidden = true
        stage.clipsToBounds = true
        stage.layer.cornerRadius = placement.cornerRadius
        stage.layer.zPosition = 1
        let lifting = Flight(origin: source, originPlacement: placement, stage: stage)
        flight = lifting
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.addSubview(stage)
        stage.layer.addSublayer(layer)
        layer.frame = stage.bounds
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
        if let destination, destination.window != nil {
            host = destination
            destination.attachVideoLayer()
        } else {
            layer.removeFromSuperlayer()
            host = nil
        }
        flight.stage.removeFromSuperview()
    }

    private struct Placement {
        let frame: CGRect
        let cornerRadius: CGFloat
        let windowBounds: CGRect

        @MainActor init?(host: PlayerLayerHostView, atRest: Bool = false) {
            guard let window = host.window, !host.bounds.isEmpty else { return nil }
            let currentFrame = host.convert(host.bounds, to: window)
            if atRest, let navigation = host.enclosingNavigationController,
               let arriving = navigation.transitionCoordinator?.view(forKey: .to) {
                // The destination may lay out while the standard push still puts it offscreen.
                // The window's video layer needs the slot in the destination's resting position.
                let incomingFrame = arriving.convert(arriving.bounds, to: window)
                let navigationFrame = navigation.view.convert(navigation.view.bounds, to: window)
                frame = currentFrame.offsetBy(dx: navigationFrame.minX - incomingFrame.minX, dy: 0)
            } else {
                frame = currentFrame
            }
            cornerRadius = host.cornerRadius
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
        var animating = false
        var finished = false

        @MainActor init(origin: PlayerLayerHostView, originPlacement: Placement, stage: UIView) {
            self.origin = origin
            originPresentation = origin.presentation
            self.originPlacement = originPlacement
            self.stage = stage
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
            guard animated, let playback, playback.state == .playing, !playback.isPictureInPictureInProgress,
                  let coordinator = transitionCoordinator,
                  let leaving = coordinator.viewController(forKey: .from),
                  let arriving = coordinator.viewController(forKey: .to),
                  leaving.isMovingFromParent || arriving === navigationController?.viewControllers.first else { return }
            playback.inlineNavigation.beginClosing(with: coordinator)
        }
    }
}
#endif

extension View {
    @ViewBuilder package func liveVideoNavigation(_ playback: LivePlayerModel) -> some View {
        #if os(iOS)
        background { LiveVideoNavigationObserver(playback: playback).allowsHitTesting(false) }
        #else
        self
        #endif
    }
}
