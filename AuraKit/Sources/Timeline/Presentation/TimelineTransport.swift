import Foundation
import Observation

import TimelineDomain

/// The Timeline's transport: play/pause and the speed ladder, driving the one shared `ScrubClock`
/// that the scrubber, the readout and every camera tile already follow.
///
/// Playback is a *clock*, not a player. Nothing here streams anything — advancing the shared instant
/// is what makes the tiles move, so the whole grid stays synchronised by construction rather than by
/// keeping N players in step with one another.
@Observable
@MainActor
public final class TimelineTransport {
    public private(set) var isPlaying = false
    public private(set) var isLivePreviewPaused = false
    public private(set) var speed: PlaybackSpeed = .oneX

    private let clock: ScrubClock
    private let now: @MainActor () -> Date
    private var gaps: [FootageGap] = []
    private var span: TimeRange
    private var liveReadoutInstant: Date?
    /// Whether the user currently owns the playhead, and whether playback was running when they
    /// took it — releasing resumes that; an explicit play/pause taken meanwhile wins instead.
    private var isInteracting = false
    private var resumeOnRelease = false

    /// How close to the live edge counts as parked on it — the playhead the auto-refresh follow
    /// leaves behind sits within sub-second drift of it.
    private static let liveEdgeTolerance: TimeInterval = 1
    var showsLivePreviews: Bool {
        !clock.isScrubbing && !isPlaying && span.end.timeIntervalSince(clock.instant) <= Self.liveEdgeTolerance
    }

    var isWallPlaying: Bool {
        showsLivePreviews ? !isLivePreviewPaused : isPlaying
    }

    /// The camera wall keeps running even between recording and overlay refreshes.
    var readoutInstant: Date {
        showsLivePreviews ? liveReadoutInstant ?? clock.instant : clock.instant
    }

    public init(clock: ScrubClock, now: @escaping @MainActor () -> Date, span: TimeRange) {
        self.clock = clock
        self.now = now
        self.span = span
    }

    public func togglePlayPause() {
        resumeOnRelease = false
        if showsLivePreviews {
            liveReadoutInstant = now()
            isLivePreviewPaused.toggle()
        } else {
            isPlaying.toggle()
            // An explicit choice in recordings replaces an earlier Live pause or play.
            isLivePreviewPaused = !isPlaying
        }
    }

    public func select(_ speed: PlaybackSpeed) {
        self.speed = speed
    }

    /// Moves the playhead by `seconds` of wall-clock time. Unlike playing, this does not step over
    /// gaps: a deliberate ten seconds back means ten seconds back, even into a stretch with nothing
    /// recorded, which is also how the user leaves one.
    public func skip(by seconds: TimeInterval) {
        clock.scrub(to: span.clamp(clock.instant.addingTimeInterval(seconds)))
    }

    /// Hands the playhead to the user — the scrubber and the transport would otherwise both drive
    /// the clock, and the drag would fight the tick. Scroll phases report this repeatedly
    /// (tracking, interacting, decelerating), so the play state is captured only on the first.
    public func beginInteraction() {
        if !isInteracting {
            isInteracting = true
            resumeOnRelease = isWallPlaying
        }
        isPlaying = false
    }

    /// The user let go: playback they were watching resumes; a pause they chose stays. Resumes by
    /// setting the recording state directly so it can't toggle the separate live preview state.
    public func endInteraction() {
        isInteracting = false
        guard resumeOnRelease else { return }
        resumeOnRelease = false
        isPlaying = !showsLivePreviews
    }

    /// A deliberate stop (leaving the screen, pushing a player over it) — unlike the interaction
    /// pair, nothing resumes afterwards.
    public func pause() {
        resumeOnRelease = false
        isPlaying = false
    }

    /// Runs the playhead for as long as the screen is on: each tick advances by the real time that
    /// actually elapsed, so a slow tick loses no wall-clock time and the readout tracks the footage
    /// rather than the tick rate. The owning `.task` cancels this when the view disappears.
    public func run(tick: Duration = .milliseconds(100)) async {
        var last = now()
        while !Task.isCancelled {
            try? await Task.sleep(for: tick)
            let current = now()
            advance(byRealSeconds: current.timeIntervalSince(last))
            // Advanced or not, the tick is spent: a paused stretch must not accumulate into a jump
            // when playback resumes.
            last = current
        }
    }

    /// Keeps playback bounded by the footage the screen currently knows about — the span's live edge
    /// grows with every auto-refresh, which is what lets playback carry on into newly recorded time.
    func update(gaps: [FootageGap], span: TimeRange) {
        self.gaps = gaps
        self.span = span
    }

    func advance(byRealSeconds seconds: TimeInterval) {
        if showsLivePreviews, !isLivePreviewPaused, !isInteracting {
            let current = now()
            if liveReadoutInstant?.timeIntervalSinceReferenceDate.rounded(.down) != current.timeIntervalSinceReferenceDate.rounded(.down) {
                liveReadoutInstant = current
            }
        }
        guard isPlaying, seconds > 0 else { return }
        switch TimelinePlayhead.advance(
            from: clock.instant,
            byRealSeconds: seconds,
            at: speed,
            over: gaps,
            liveEdge: span.end
        ) {
        case .moved(let instant):
            clock.scrub(to: instant)
        case .reachedLiveEdge(let instant):
            clock.scrub(to: instant)
            isPlaying = false
        }
    }
}
