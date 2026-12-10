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
    private let retryLive: (() -> Void)?
    private let railHeader: RailHeader
    private let video: Video

    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.cameraAreaHighlights) private var cameraAreaHighlights
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    /// The live transform `ZoomableContainer` reports, fed to `AuroraZoomChrome` — see
    /// `LiveVideoLayout`'s identical property for why this is `@State`, not a local in `slot()`.
    @State private var zoomTransform = ZoomTransform.standard()
    @State private var disclosure: RecordingTimelineDisclosure
    @State private var expandedControlsHeight: CGFloat = 0

    private static var railWidth: CGFloat { 168 }
    private static var handleSize: CGFloat { 44 }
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
        retryLive: (() -> Void)? = nil,
        startsWithTimelineExpanded: Bool = true,
        railHeader: RailHeader = EmptyView(),
        @ViewBuilder video: () -> Video
    ) {
        self.state = state
        self.actions = actions
        self.filmstrip = filmstrip
        self.livePlayback = livePlayback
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
                .animation(reduceMotion ? nil : .default, value: disclosure)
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
        let availableHeight = availableVideoHeight(in: canvas, bottomInset: insets.bottom)
        let boxWidth = min(canvas.width, availableHeight * 16 / 9)
        let boxSize = CGSize(width: boxWidth, height: boxWidth * 9 / 16)
        return growingAboveThePanel(
            boxSize: boxSize, canvas: canvas, insets: insets, availableHeight: availableHeight, panelArrangement: .stacked
        )
        .auroraBackground()
        // `.top` too, not just `.bottom` — `growableSlot` inside `growingAboveThePanel` already
        // paints behind the nav bar on its own (its own explicit `growthCanvas` frame plus its own
        // `.ignoresSafeArea(edges: .top)`); without it here too, the background and `surfaceHighlight`
        // (meant to outline everything zoomed footage may legitimately cover) would stop short of
        // it, understating the true growth extent.
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .overlay { surfaceHighlight }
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
                disclosureHandle(at: .trailing)
                if disclosure == .expanded {
                    panel(.rail)
                        .frame(width: Self.railWidth)
                        .transition(.opacity)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.trailing, insets.trailing)
            .padding(.bottom, insets.bottom)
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
        let availableHeight = availableVideoHeight(in: canvas, bottomInset: insets.bottom)
        let boxWidth = min(max(0, canvas.width - 40), Self.splitPanelMaxWidth, availableHeight * 16 / 9)
        let boxSize = CGSize(width: boxWidth, height: boxWidth * 9 / 16)
        return growingAboveThePanel(
            boxSize: boxSize, canvas: canvas, insets: insets, availableHeight: availableHeight, panelArrangement: .split
        )
        .auroraBackground()
        // `.top` too — see `stacked`'s identical reasoning.
        .ignoresSafeArea(.container, edges: [.top, .bottom])
        .overlay { surfaceHighlight }
    }

    /// `.stacked` and `.split`'s shared composition: the video sits centred in the gap between the
    /// top of `canvas` (the nav bar's bottom edge — see `body`'s doc comment) and the panel, at
    /// rest, but is free to grow past *both* boundaries when zoomed, all the way past the true
    /// screen edges — behind the nav bar and behind the panel — matching `LiveVideoLayout`. The two
    /// states need different reference frames: growth uses `growthCanvas` (`canvas` plus the nav
    /// bar's own height, via an explicit frame on `growableSlot` plus `.ignoresSafeArea(edges: .top)`
    /// — the picture is otherwise capped at the nav bar's bottom edge no matter how far zoomed, same
    /// gap `LiveVideoLayout.cardVideoSurface`'s own `growthCanvas` fixed), while the rest-state
    /// position uses the measured height of the expanded controls and the fixed height of the
    /// handle. Keeping those measurements separate gives the picture its new position in the
    /// same animation as the disclosure.
    private func growingAboveThePanel(
        boxSize: CGSize,
        canvas: CGSize,
        insets: EdgeInsets,
        availableHeight: CGFloat,
        panelArrangement: RecordingTimelinePanel<RailHeader>.Arrangement
    ) -> some View {
        let insetTop = insets.top
        let topInset = max(0, (availableHeight - boxSize.height) / 2)
        // `growableSlot` gets an *explicit* frame taller than `canvas` by `insetTop` — the nav bar's
        // own height, which `canvas` (like `LiveVideoLayout`'s `restCanvas`) already excludes — plus
        // `.ignoresSafeArea(edges: .top)`, so it measures and clips against the true screen top
        // instead of stopping at the nav bar's bottom edge. Same mechanism as
        // `LiveVideoLayout.cardVideoSurface`'s `growthCanvas`, adapted for `.top` alignment: content
        // there renders flush to *this bigger frame's* own top, so the rest-state box needs the
        // extra `insetTop` folded into its downward shift too, or it would sit `insetTop` too high —
        // poking out from behind the nav bar even at rest.
        let growthCanvas = CGSize(width: canvas.width, height: canvas.height + insetTop)
        // The panel sits in its own `VStack` with a leading `Spacer`, not directly in the outer
        // `ZStack` — a bare `ZStack` proposes its own (canvas-sized) size to *every* child
        // uniformly, and `RecordingTimelinePanel`'s content has enough internal flexibility to
        // actually grow into that oversized proposal (confirmed: it visibly expanded to swallow
        // the whole canvas, hiding the video entirely, before this was caught and fixed). A
        // `VStack` measures the panel at its own intrinsic height first and hands only the
        // *leftover* space to the `Spacer` — the same reason the original, pre-growth `VStack`
        // layout never had this problem.
        return ZStack {
            growableSlot(boxSize: boxSize, alignment: .top, topInset: topInset + insetTop)
                .frame(width: growthCanvas.width, height: growthCanvas.height)
                .ignoresSafeArea(edges: .top)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    disclosureHandle(at: .bottom)
                    if disclosure == .expanded {
                        panel(panelArrangement)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { expandedControlsHeight = $0 }
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, disclosure.additionalBottomPadding(safeAreaInset: insets.bottom))
                .auroraSheet(edge: .bottom, showsGrabber: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    /// the picture has grown beyond it.
    private func growableSlot(boxSize: CGSize, alignment: Alignment, topInset: CGFloat = 0) -> some View {
        let chrome = AuroraZoomChrome(scale: zoomTransform.scale)
        return ZStack(alignment: alignment) {
            video
                .frame(width: boxSize.width, height: boxSize.height)
                .background(Color.auroraBase)
                // Rounded to match the sharp layer's own clip and its mask — otherwise the
                // blurred backdrop's square corners peek past the border's rounded ones.
                .clipShape(RoundedRectangle(cornerRadius: Self.videoCornerRadius * chrome.borderOpacity, style: .continuous))
                .scaleEffect(zoomTransform.scale)
                .offset(zoomTransform.offset)
                .offset(y: topInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .clipped()
                .blur(radius: chrome.imageBlurRadius)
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
                // Rounded to match the sharp layer's own clip — see `LiveVideoLayout.videoSurface`'s
                // identical mask for why a plain rectangle here would cut a hard square corner at
                // the box's fixed edge once the scaled content's own rounding moves past it.
                RoundedRectangle(cornerRadius: Self.videoCornerRadius * chrome.borderOpacity, style: .continuous)
                    .frame(width: boxSize.width, height: boxSize.height)
                    .offset(y: topInset)
            }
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
            LiveVideoSurface(model: livePlayback)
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
        state.slot == .footage ? 1 : 0
    }

    /// One crossfade for the card and the message, both directions; cut under Reduce Motion.
    private var slotCrossfade: Animation? {
        reduceMotion ? nil : .auroraSlotCrossfade
    }

    private func availableVideoHeight(in canvas: CGSize, bottomInset: CGFloat) -> CGFloat {
        let controlsHeight = disclosure == .expanded ? expandedControlsHeight : 0
        let padding = disclosure.additionalBottomPadding(safeAreaInset: bottomInset)
        return max(0, canvas.height - padding - Self.handleSize - controlsHeight)
    }

    private func disclosureHandle(at edge: AuroraSheetEdge) -> some View {
        Button {
            disclosure = disclosure == .expanded ? .collapsed : .expanded
        } label: {
            switch edge {
            case .bottom:
                Capsule()
                    .fill(.auroraGrabber)
                    .frame(width: 36, height: 5)
                    .frame(width: 60, height: Self.handleSize)
                    .contentShape(.rect)
            case .trailing:
                Capsule()
                    .fill(.auroraGrabber)
                    .frame(width: 5, height: 32)
                    .frame(width: Self.handleSize, height: 64)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(disclosure == .expanded ? "Hide timeline controls" : "Show timeline controls")
        .accessibilityIdentifier("recording-timeline-disclosure")
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            let translation = CGSize(
                width: layoutDirection == .rightToLeft ? -value.translation.width : value.translation.width,
                height: value.translation.height
            )
            disclosure.applyDrag(translation, edge: edge)
        })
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
