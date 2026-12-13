import SwiftUI

import CommonDesign
import CommonPlayer

/// The Timeline-detail screen's on-screen composition: one camera's footage with the timeline panel
/// against it, in the arrangement the available space calls for.
///
/// - **Phone upright** — the footage sits centred in the gap between the nav bar and the panel at
///   rest, same as Live's own card; zoomed in, the picture grows past that rest-state card, past
    ///   the panel's own space too, all the way to the screen edge, with the panel floating on top —
///   same as `.split`.
/// - **Phone on its side** — the footage takes the space beside a tall rail down the trailing
///   edge; the same rule, sideways, but this one doesn't grow past its own box yet (see `rail`'s
///   doc comment).
/// - **iPad and Mac** — a 16:9 hero centred above the panel at rest; zoomed in, same
///   growth-behind-the-panel treatment as phone-upright.
///
/// The video is pinch-zoomable everywhere. At rest every arrangement's video sits in a
/// gradient-rimmed card matching the Live screen; `AuroraZoomChrome` fades that border out and
/// blurs the picture as a pinch begins, then clears the blur back to sharp as it approaches filling
/// the available canvas — one curve, shared with Live, so all three player screens read the same
/// way at any zoom level. `.stacked`/`.split` let the picture grow past its own rest-state card,
/// unbound, all the way to the screen's edge, exactly like Live (`growableSlot`); `.rail` still
/// clips hard at its own box, which is both the rest-state card and the outer growth boundary
/// there (`slot`). The chrome and the panel live outside the zoom and never scale.
///
/// **The card exists only while there is a picture in it.** Over a gap, while loading, or with the
/// server unreachable, the picture, its letterbox, the rim and the glow all go together — one
/// crossfade — and `RecordingHeroOverlay` says why in the rest rect, on the aurora. The rest rect
/// itself never changes, so nothing else on the screen moves, and the zoom transform is kept, so
/// the picture comes back at the zoom it left at.
///
/// Split out from `RecordingPlayerView` so every arrangement can be screenshot-tested over a
/// placeholder, with literal state and no player — and with `cameraAreaHighlights` on, the
/// baselines outline the surface and the slot so a panel creeping over the picture is caught here.
public struct RecordingDetailLayout<Video: View, RailHeader: View>: View {
    private let state: RecordingDetailState
    private let actions: RecordingDetailActions
    private let filmstrip: RecordingFilmstripStore
    private let livePlayback: LivePlayerModel?
    private let openingStill: Image?
    private let retryLive: (() -> Void)?
    private let railHeader: RailHeader
    private let video: Video

    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.cameraAreaHighlights) private var cameraAreaHighlights
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The live transform `ZoomableContainer` reports, fed to `AuroraZoomChrome` — see
    /// `LiveVideoLayout`'s identical property for why this is `@State`, not a local in `slot()`.
    @State private var zoomTransform = ZoomTransform.standard()
    @State private var disclosure: RecordingTimelineDisclosure
    @State private var expandedControlsHeight: CGFloat?
    @GestureState private var disclosureDrag: CGSize?

    private static var railWidth: CGFloat { 168 }
    private static var splitPanelMaxWidth: CGFloat { 1_100 }
    /// Matches `LiveVideoArrangement.card`'s frame exactly, so the resting picture reads the same
    /// on both screens.
    private static var videoCornerRadius: CGFloat { 22 }
    private static var videoRimWidth: CGFloat { 1.5 }

    public init(
        state: RecordingDetailState,
        actions: RecordingDetailActions,
        filmstrip: RecordingFilmstripStore,
        livePlayback: LivePlayerModel? = nil,
        openingStill: Image? = nil,
        retryLive: (() -> Void)? = nil,
        startsWithTimelineExpanded: Bool = true,
        railHeader: RailHeader = EmptyView(),
        @ViewBuilder video: () -> Video
    ) {
        self.state = state
        self.actions = actions
        self.filmstrip = filmstrip
        self.livePlayback = livePlayback
        self.openingStill = openingStill
        self.retryLive = retryLive
        _disclosure = State(initialValue: startsWithTimelineExpanded ? .expanded : .collapsed)
        self.railHeader = railHeader
        self.video = video()
    }

    public var body: some View {
        // A `GeometryReader` reads the real safe-area insets in one layout pass — a `@State`
        // measurement settles a pass later, which would leave the panel content misjudging the
        // indicator's height for one frame (0.5.2 snapshot-determinism rule).
        GeometryReader { proxy in
            arrangedContent(insets: proxy.safeAreaInsets, canvas: proxy.size)
                .modifier(TimelineDisclosureMotion(disclosure: disclosure, translation: disclosureDrag))
        }
    }

    @ViewBuilder
    private func arrangedContent(insets: EdgeInsets, canvas: CGSize) -> some View {
        switch arrangement {
        case .stacked: stacked(insets: insets, canvas: canvas)
        case .rail: rail(insets: insets)
        case .split: split(insets: insets, canvas: canvas)
        }
    }

    /// `boxSize` is the 16:9 card `.aspectRatio(16/9, .fit)` would have produced against the full
    /// `canvas` width, computed by hand because `growableSlot` needs it explicitly (see that
    /// function's doc comment for why) — capped by `availableHeight` too (same technique as
    /// `LiveVideoArrangement.metrics(canvas:)`'s own `min(canvas.width - 32, canvas.height * 16/9)`),
    /// not just width, so the box can never be intrinsically taller than the space actually left
    /// above the panel — a wide-but-short canvas otherwise produces a box that overlaps the panel
    /// no matter how the *centering* math is done, since there's nowhere non-overlapping to center
    /// it into.
    private func stacked(insets: EdgeInsets, canvas: CGSize) -> some View {
        let availableHeight = availableVideoHeight(in: canvas)
        let boxWidth = min(canvas.width, availableHeight * 16 / 9)
        let boxSize = CGSize(width: boxWidth, height: boxWidth * 9 / 16)
        return growingAboveThePanel(
            boxSize: boxSize, canvas: canvas, insets: insets, availableHeight: availableHeight, panelArrangement: .stacked
        )
        .auroraBackground()
    }

    /// The landscape rail sits beside the video. The aspect-fit bounds remain the video's
    /// zoom boundary, even as the rail gives space back to the picture.
    private func rail(insets: EdgeInsets) -> some View {
        HStack(spacing: 10) {
            slot()
                .aspectRatio(16 / 9, contentMode: .fit)
                .padding(.leading, 10)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                TimelineDisclosureHandle(
                    edge: .trailing, controlsExtent: Self.railWidth, identifier: "recording-timeline-disclosure",
                    disclosure: $disclosure, drag: $disclosureDrag
                )
                panel(.rail)
                    .frame(width: Self.railWidth)
                    .frame(width: disclosure.visibleControlsExtent(
                        fullExtent: Self.railWidth, translation: disclosureDrag, edge: .trailing
                    ), alignment: .leading)
                    .clipped()
                    .contentShape(.rect)
                    .allowsHitTesting(disclosure == .expanded)
                    .accessibilityHidden(disclosure == .collapsed)
            }
            .frame(maxHeight: .infinity)
            .padding(.trailing, insets.trailing)
            .padding(.bottom, insets.bottom)
            .modifier(TimelineDisclosureBackgroundDrag(
                edge: .trailing, controlsExtent: Self.railWidth, disclosure: $disclosure, drag: $disclosureDrag
            ))
            .auroraSheet(edge: .trailing, showsGrabber: false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .auroraBackground()
        // Both ignored edges carry content (the rail and, inside it, the new Live pill row), so
        // both are paid back above — a single blanket `[.bottom, .trailing]` here with only the
        // trailing edge repaid is exactly how the rail's last row ends up under the indicator.
        .ignoresSafeArea(.container, edges: [.trailing, .bottom])
        .overlay { surfaceHighlight }
    }

    private func split(insets: EdgeInsets, canvas: CGSize) -> some View {
        // The horizontal padding is reserved from the canvas *before* the max-width cap applies —
        // `min(canvas.width, cap) - 40` is wrong when `canvas.width - 40` already undercuts `cap`.
        // Also capped by `availableHeight` — see `stacked`'s identical reasoning; a wide, short
        // iPad-landscape canvas is exactly the case where a width-only cap produces a box taller
        // than the space actually free above the panel.
        let availableHeight = availableVideoHeight(in: canvas)
        let boxWidth = min(max(0, canvas.width - 40), Self.splitPanelMaxWidth, availableHeight * 16 / 9)
        let boxSize = CGSize(width: boxWidth, height: boxWidth * 9 / 16)
        return growingAboveThePanel(
            boxSize: boxSize, canvas: canvas, insets: insets, availableHeight: availableHeight, panelArrangement: .split
        )
        .auroraBackground()
    }

    /// The controls sit in the safe area. The glass extends behind system chrome and the
    /// video has a separate canvas for zooming behind the navigation bar and timeline.
    private func growingAboveThePanel(
        boxSize: CGSize,
        canvas: CGSize,
        insets: EdgeInsets,
        availableHeight: CGFloat,
        panelArrangement: RecordingTimelinePanel<RailHeader>.Arrangement
    ) -> some View {
        let topInset = max(0, (availableHeight - boxSize.height) / 2)
        let growthHeight = canvas.height + insets.top + insets.bottom
        return Color.clear
            .frame(width: canvas.width, height: canvas.height)
            .overlay(alignment: .top) {
                growableSlot(boxSize: boxSize, alignment: .top, topInset: topInset + insets.top)
                    .frame(width: canvas.width, height: growthHeight)
                    .offset(y: -insets.top)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    TimelineDisclosureHandle(
                        edge: .bottom, controlsExtent: expandedControlsHeight ?? 0, identifier: "recording-timeline-disclosure",
                        disclosure: $disclosure, drag: $disclosureDrag
                    )
                    panel(panelArrangement)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { expandedControlsHeight = $0 }
                        .modifier(TimelineBottomControls(
                            visibleHeight: visibleBottomControlsHeight, disclosure: disclosure,
                            fullHeight: expandedControlsHeight, bottomInset: insets.bottom
                        ))
                }
                .frame(maxWidth: .infinity)
                .modifier(TimelineDisclosureBackgroundDrag(
                    edge: .bottom, controlsExtent: expandedControlsHeight ?? 0, disclosure: $disclosure, drag: $disclosureDrag
                ))
                .auroraSheet(edge: .bottom, showsGrabber: false)
            }
            .overlay(alignment: .top) {
                surfaceHighlight
                    .frame(width: canvas.width, height: growthHeight)
                    .offset(y: -insets.top)
                    .allowsHitTesting(false)
            }
    }

    /// The rail's zoomable video area — the video's own aspect-fit bounds are both the rest-state
    /// card and the outer growth boundary here (see `rail`'s own doc comment for why this one
    /// doesn't grow past its box the way `growableSlot` does). At rest the video letterboxes
    /// inside this slot — the one part of the screen the panel never covers. The chrome overlays
    /// the slot *outside* the zoom, so the badges stay put and legible while the picture scales
    /// under them. The letterbox colour is painted *outside* the zoom, fixed behind the
    /// container's own bounds, so it never pans or scales with a pinch the way the picture does.
    ///
    /// The sharp, gesture-driving `ZoomableContainer` sits directly on top of an identically
    /// scaled, blurred backdrop; both are exactly the same size here (box == canvas, no growth),
    /// and *both* are clipped to the same rounded rect, so the opaque sharp layer fully covers the
    /// backdrop everywhere and no blur ever shows — correct, since there's no "outside the box"
    /// region on this arrangement for it to read as. The backdrop's own rounding still matters even
    /// though it's fully covered at rest: without it, its square corners peek out from behind the
    /// sharp layer's rounded ones right at the 4 corners, where the two shapes actually differ.
    private func slot() -> some View {
        let chrome = AuroraZoomChrome(scale: zoomTransform.scale)
        return ZStack {
            video
                .background(Color.auroraBase)
                // Rounded to match the sharp layer's own clip: the sharp layer is clipped to a
                // rounded rect, not a plain rectangle, so it doesn't actually cover this backdrop's
                // 4 corners even though the two are otherwise the same size — an unrounded backdrop
                // peeks out from behind the rounded sharp layer right there.
                .clipShape(RoundedRectangle(cornerRadius: Self.videoCornerRadius * chrome.borderOpacity, style: .continuous))
                .scaleEffect(zoomTransform.scale)
                .offset(zoomTransform.offset)
                .blur(radius: chrome.imageBlurRadius)
            ZoomableContainer(
                onSingleTap: {},
                clipsContent: true,
                onTransformChange: { zoomTransform = $0 }
            ) {
                foregroundVideo
                    .background(Color.auroraBase)
                    .clipShape(RoundedRectangle(cornerRadius: Self.videoCornerRadius * chrome.borderOpacity, style: .continuous))
            }
        }
        .opacity(pictureOpacity)
        .allowsHitTesting(state.slot == .footage)
        .overlay {
            AuroraZoomFrame(cornerRadius: Self.videoCornerRadius, lineWidth: Self.videoRimWidth, opacity: chrome.borderOpacity * pictureOpacity)
        }
        .auroraCardGlow(opacity: chrome.borderOpacity * pictureOpacity)
        .overlay { heroOverlay }
        .overlay { slotHighlight }
        .animation(slotCrossfade, value: state.slot)
    }

    /// `stacked` and `split`'s zoomable video area: the picture grows past its own rest-state
    /// card, unbound, all the way to filling the caller's full canvas — matching Live. `boxSize`
    /// is the rest-state card's own size; the caller must offer a canvas *larger* than it (via
    /// `.frame(maxWidth: .infinity, maxHeight: .infinity)` somewhere above this in the view tree)
    /// for there to be anything to grow into, and `alignment` says where the card sits within
    /// that larger canvas (`.top`, for both callers — `growingAboveThePanel` centers the card
    /// above the panel via `topInset`, a *visual* shift, not by changing this alignment; see
    /// `LiveVideoLayout.videoSurface` for the `.center` version of the same underlying pattern).
    ///
    /// `topInset` must be applied as a rendering-only shift on each piece individually (`.offset`
    /// on the two video layers, matching `ZoomableContainer`'s own `restOffset`; `.offset` on the
    /// mask and the fixed overlays), never as `.padding` on this whole function's *return value* —
    /// that was the previous, wrong approach, and it silently broke growth: padding this view
    /// shrinks what it reports as its own size to its parent, which is exactly the size
    /// `ZoomableContainer`'s internal `GeometryReader` reads as the canvas to grow into and clip
    /// against — so the growable area was quietly `topInset` points shorter than the true canvas,
    /// unable to reach the actual top edge no matter how far zoomed. Reported directly: "the image
    /// is bounded to do not exceed the top bound."
    ///
    /// The blur only ever shows in the picture that's grown *past* the card's rest-state rect, not
    /// the whole picture: a non-interactive mirror of the same content, scaled and panned
    /// identically, sits behind it blurred and canvas-filling; the real, sharp, gesture-driving
    /// `ZoomableContainer` sits in front, masked down to just the card's own rect at `alignment`,
    /// so the sharp copy is all that shows there and the blurred mirror only shows through where
    /// the picture has grown beyond it. Live applies the blur over the spill from one native
    /// surface, so its Picture in Picture layer stays attached throughout the zoom.
    private func growableSlot(boxSize: CGSize, alignment: Alignment, topInset: CGFloat = 0) -> some View {
        let chrome = AuroraZoomChrome(scale: zoomTransform.scale)
        return ZStack(alignment: alignment) {
            if livePlayback == nil {
                video
                    .frame(width: boxSize.width, height: boxSize.height)
                    .background(Color.auroraBase)
                    .clipShape(RoundedRectangle(cornerRadius: Self.videoCornerRadius * chrome.borderOpacity, style: .continuous))
                    .scaleEffect(zoomTransform.scale)
                    .offset(zoomTransform.offset)
                    .offset(y: topInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                    .clipped()
                    .blur(radius: chrome.imageBlurRadius)
            }
            ZoomableContainer(
                onSingleTap: {},
                clipsContent: true,
                alignment: alignment,
                contentSize: boxSize,
                restOffset: CGSize(width: 0, height: topInset),
                onTransformChange: { zoomTransform = $0 }
            ) {
                foregroundVideo
                    .frame(width: boxSize.width, height: boxSize.height)
                    .background(Color.auroraBase)
                    .clipShape(RoundedRectangle(cornerRadius: Self.videoCornerRadius * chrome.borderOpacity, style: .continuous))
            }
            .mask(alignment: alignment) {
                RecordingDetailZoomMask(
                    showsLiveSurface: livePlayback != nil,
                    cornerRadius: Self.videoCornerRadius * chrome.borderOpacity,
                    restingSize: boxSize,
                    topInset: topInset
                )
            }
            .modifier(RecordingDetailLiveZoomBlur(
                restingSize: boxSize, alignment: alignment, topInset: topInset,
                cornerRadius: Self.videoCornerRadius * chrome.borderOpacity,
                transform: zoomTransform, isLive: livePlayback != nil
            ))
        }
        .opacity(pictureOpacity)
        .allowsHitTesting(state.slot == .footage)
        .overlay(alignment: alignment) {
            AuroraZoomFrame(cornerRadius: Self.videoCornerRadius, lineWidth: Self.videoRimWidth, opacity: chrome.borderOpacity * pictureOpacity)
                .frame(width: boxSize.width, height: boxSize.height)
                .offset(y: topInset)
        }
        .auroraCardGlow(opacity: chrome.borderOpacity * pictureOpacity)
        .overlay(alignment: alignment) {
            heroOverlay
                .frame(width: boxSize.width, height: boxSize.height)
                .offset(y: topInset)
        }
        .overlay(alignment: alignment) {
            slotHighlight
                .frame(width: boxSize.width, height: boxSize.height)
                .offset(y: topInset)
        }
        .animation(slotCrossfade, value: state.slot)
    }

    @ViewBuilder private var foregroundVideo: some View {
        if let livePlayback {
            LiveVideoSurface(model: livePlayback, cornerRadius: Self.videoCornerRadius, openingStill: openingStill)
        } else {
            video
        }
    }

    private var heroOverlay: some View {
        RecordingHeroOverlay(
            state: state,
            toggleMute: actions.toggleMute,
            retryLive: retryLive,
            livePlayback: livePlayback
        )
    }

    /// The card — picture, letterbox, rim and glow — is drawn only while there is a picture in it.
    /// Hidden, not removed: the zoom container stays in the tree so its transform survives a gap.
    private var pictureOpacity: Double {
        if state.slot == .footage { return 1 }
        if state.slot == .loading, let livePlayback, livePlayback.hasReadyFrame || openingStill != nil { return 1 }
        return 0
    }

    /// One crossfade for the card and the message, both directions; cut under Reduce Motion.
    private var slotCrossfade: Animation? {
        reduceMotion ? nil : .auroraSlotCrossfade
    }

    private func availableVideoHeight(in canvas: CGSize) -> CGFloat {
        max(0, canvas.height - (visibleBottomControlsHeight ?? 0) - TimelineDisclosureHandle.bottomHeight)
    }

    private var visibleBottomControlsHeight: CGFloat? {
        guard let expandedControlsHeight else {
            return disclosure == .collapsed ? 0 : nil
        }
        return disclosure.visibleControlsExtent(fullExtent: expandedControlsHeight, translation: disclosureDrag, edge: .bottom)
    }

    private func panel(_ arrangement: RecordingTimelinePanel<RailHeader>.Arrangement) -> some View {
        RecordingTimelinePanel(
            arrangement: arrangement, state: state, actions: actions, filmstrip: filmstrip, railHeader: railHeader
        )
    }

    /// Diagnostics for the screenshot suite: everything zoomed footage may cover. Drawn above the
    /// panel on purpose — the surface legitimately runs under it.
    @ViewBuilder private var surfaceHighlight: some View {
        if cameraAreaHighlights {
            areaHighlight(CameraAreaHighlights.surface, label: "SURFACE", labelAt: .bottomTrailing)
        }
    }

    /// Diagnostics for the screenshot suite: the resting video's space. Any glass over this
    /// outline in a baseline is a layout regression.
    @ViewBuilder private var slotHighlight: some View {
        if cameraAreaHighlights {
            areaHighlight(CameraAreaHighlights.slot, label: "CAMERA SLOT", labelAt: .bottomLeading)
        }
    }

    private func areaHighlight(_ color: Color, label: String, labelAt alignment: Alignment) -> some View {
        Rectangle()
            .fill(color.opacity(0.08))
            .overlay {
                Rectangle().strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            }
            .overlay(alignment: alignment) {
                Text(label)
                    .auroraText(.overline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(color.opacity(0.85), in: Capsule())
                    .padding(10)
                    .fixedSize()
            }
            .allowsHitTesting(false)
    }

    /// Wide and short is a phone on its side — iPad reports a regular height in every orientation
    /// and multitasking mode, and macOS has no size class at all, so both take the split.
    private var arrangement: RecordingTimelinePanel<RailHeader>.Arrangement {
        #if os(iOS)
        if verticalSizeClass == .compact { return .rail }
        return horizontalSizeClass == .compact ? .stacked : .split
        #else
        return .split
        #endif
    }
}

struct RecordingDetailZoomMask: View {
    let showsLiveSurface: Bool
    let cornerRadius: CGFloat
    let restingSize: CGSize
    let topInset: CGFloat

    @ViewBuilder var body: some View {
        if showsLiveSurface {
            Rectangle()
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .frame(width: restingSize.width, height: restingSize.height)
                .offset(y: topInset)
        }
    }
}

struct RecordingDetailLiveZoomBlur: ViewModifier {
    let restingSize: CGSize
    let alignment: Alignment
    let topInset: CGFloat
    let cornerRadius: CGFloat
    let transform: ZoomTransform
    var isLive: Bool = true

    func body(content: Content) -> some View {
        let intensity = AuroraZoomChrome(scale: transform.scale).blurIntensity
        content
            .overlay {
                if isLive, intensity > 0 {
                    GeometryReader { proxy in
                        let centerY = alignment == .top ? restingSize.height / 2 : proxy.size.height / 2
                        RoundedRectangle(cornerRadius: cornerRadius * transform.scale, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .frame(width: restingSize.width * transform.scale, height: restingSize.height * transform.scale)
                            .position(
                                x: proxy.size.width / 2 + transform.offset.width,
                                y: centerY + topInset + transform.offset.height
                            )
                    }
                    .mask {
                        Rectangle()
                            .overlay(alignment: alignment) {
                                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                    .frame(width: restingSize.width, height: restingSize.height)
                                    .offset(y: topInset)
                                    .blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                    .opacity(intensity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}
