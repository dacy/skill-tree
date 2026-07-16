import SwiftUI

// MARK: - Zoom / pan container

/// Pinch-zoom and drag-pan around content laid out in a fixed content-space
/// frame. Screen point = offset + scale × content point (scale is anchored
/// .topLeading so the math stays linear). Double-tap fits the whole tree;
/// the initial state is fitted too.
///
/// Salvaged from docs/superpowers/plans/2026-07-09-rpg-skill-graph.md
/// (lines 1356–1472); fit behavior amended 2026-07-15 for the full-ladder
/// bottom-up tree (fit may go below minScale; overflow anchors bottom).
struct ZoomPanContainer<Content: View>: View {
    let contentSize: CGSize
    @ViewBuilder let content: () -> Content

    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    /// Steady-state transform captured when a gesture begins, so per-frame
    /// magnification (relative to gesture start) never compounds.
    @State private var gestureStart: (scale: CGFloat, offset: CGSize)?
    /// The scale the last fit-to-content produced. A full 5-tier ladder can
    /// need less than `minScale` to fit; the fitted scale becomes the
    /// effective zoom-out floor so "fitted" is always a reachable state.
    @State private var fittedScale: CGFloat = 1

    private let minScale: CGFloat = 0.5
    private let maxScale: CGFloat = 3

    private var effectiveMinScale: CGFloat { min(minScale, fittedScale) }

    var body: some View {
        GeometryReader { proxy in
            content()
                .frame(width: contentSize.width, height: contentSize.height, alignment: .topLeading)
                .scaleEffect(scale, anchor: .topLeading)
                .offset(offset)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .gesture(zoomAndPan(viewport: proxy.size))
                .onTapGesture(count: 2) {
                    withAnimation(Theme.gentleSpring) { fitToContent(viewport: proxy.size) }
                }
                .onAppear { fitToContent(viewport: proxy.size) }
                // onAppear fires on the FIRST layout pass, when the
                // GeometryReader may still be offered space that siblings
                // (the header card) claim a pass later — refit when the
                // viewport settles, or the transform is permanently computed
                // for a taller viewport and the bottom rows land offscreen.
                .onChange(of: proxy.size) { _, newSize in
                    guard gestureStart == nil else { return }
                    fitToContent(viewport: newSize)
                }
        }
        .clipped()
    }

    private func zoomAndPan(viewport: CGSize) -> some Gesture {
        MagnifyGesture()
            .simultaneously(with: DragGesture())
            .onChanged { value in
                let start = gestureStart ?? (scale: scale, offset: offset)
                gestureStart = start

                var newScale = start.scale
                var newOffset = start.offset

                if let magnify = value.first {
                    let m = magnify.magnification
                    newScale = start.scale * m
                    // Keep the content point under the pinch fixed on screen:
                    // offset' = anchor − m·(anchor − offset).
                    let anchor = CGPoint(
                        x: magnify.startAnchor.x * viewport.width,
                        y: magnify.startAnchor.y * viewport.height
                    )
                    newOffset = CGSize(
                        width: anchor.x - m * (anchor.x - start.offset.width),
                        height: anchor.y - m * (anchor.y - start.offset.height)
                    )
                }
                if let drag = value.second {
                    newOffset.width += drag.translation.width
                    newOffset.height += drag.translation.height
                }
                scale = newScale
                offset = newOffset
            }
            .onEnded { _ in
                gestureStart = nil
                withAnimation(Theme.gentleSpring) { clampTransform(viewport: viewport) }
            }
    }

    /// Snap scale back into [minScale, maxScale] (keeping the viewport center
    /// fixed) and keep the content from being panned fully off screen.
    private func clampTransform(viewport: CGSize) {
        let clampedScale = min(max(scale, effectiveMinScale), maxScale)
        if clampedScale != scale {
            let center = CGPoint(x: viewport.width / 2, y: viewport.height / 2)
            let m = clampedScale / scale
            offset = CGSize(
                width: center.x - m * (center.x - offset.width),
                height: center.y - m * (center.y - offset.height)
            )
            scale = clampedScale
        }

        let scaled = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        // If the content overflows the viewport on an axis, keep it covering
        // the viewport; if it fits, keep it fully inside.
        offset.width = clamp(
            offset.width,
            lower: min(viewport.width - scaled.width, 0),
            upper: max(viewport.width - scaled.width, 0)
        )
        offset.height = clamp(
            offset.height,
            lower: min(viewport.height - scaled.height, 0),
            upper: max(viewport.height - scaled.height, 0)
        )
    }

    private func fitToContent(viewport: CGSize) {
        guard viewport.width > 0, viewport.height > 0,
              contentSize.width > 0, contentSize.height > 0 else { return }
        let fit = min(viewport.width / contentSize.width, viewport.height / contentSize.height)
        scale = min(fit, maxScale)
        fittedScale = scale
        let scaled = CGSize(width: contentSize.width * scale, height: contentSize.height * scale)
        offset = CGSize(
            width: (viewport.width - scaled.width) / 2,
            // Tier 1 lives at the BOTTOM of content space (bottom-up tree);
            // if the content still can't all fit, keep the bottom in view —
            // that's the actionable frontier.
            height: scaled.height <= viewport.height
                ? (viewport.height - scaled.height) / 2
                : viewport.height - scaled.height
        )
    }

    private func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        min(max(value, lower), upper)
    }
}
