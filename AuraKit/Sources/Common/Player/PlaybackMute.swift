import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
public final class PlaybackMute {
    public private(set) var isMuted = false
    public private(set) var hasLoaded: Bool

    // Keep active native playback in sync even after its view hands control to Picture-in-Picture.
    @ObservationIgnored private let players = NSHashTable<AVPlayer>.weakObjects()
    private let storage: Storage

    public convenience init() {
        self.init(isMuted: false)
    }

    package init(isMuted: Bool) {
        self.isMuted = isMuted
        storage = .local
        hasLoaded = true
    }

    public init(toggleSaved: @escaping @MainActor () -> Void) {
        storage = .saved(toggleSaved)
        hasLoaded = false
    }

    public func attach(_ player: AVPlayer) {
        player.isMuted = isMuted
        players.add(player)
    }

    func detach(_ player: AVPlayer) {
        players.remove(player)
    }

    public func apply(_ isMuted: Bool) {
        self.isMuted = isMuted
        for player in players.allObjects {
            player.isMuted = isMuted
        }
        hasLoaded = true
    }

    public func toggle() {
        switch storage {
        case .local: apply(!isMuted)
        case .saved(let toggleSaved): toggleSaved()
        }
    }

    private enum Storage {
        case local
        case saved(@MainActor () -> Void)
    }
}
