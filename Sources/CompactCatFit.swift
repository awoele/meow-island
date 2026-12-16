import CoreGraphics

/// Collapsed-island framing that makes Gongzhu read as the same size in every form.
///
/// The six form APNGs were generated and cropped separately, so the cat's head takes a
/// different share of each canvas and the canvases have different aspect ratios. Fitting
/// each one into the same small box therefore made agent/chat look larger and create/chill
/// smaller and lower. Here every form is scaled so the distance between the eyes matches,
/// and positioned so the eyes sit on the same line — while the whole cat (ears to cushion)
/// still stays inside the menu-bar strip.
///
/// Numbers are source-pixel measurements of the bundled APNGs (median over frames,
/// measured 2026-11-20). If the loaded art has a different size (imported/custom art),
/// `rect` returns nil and the caller keeps its generic fitting.
enum CompactCatFit {
    struct Metrics {
        let width, height: CGFloat
        let eyeDistance, eyeX, eyeY: CGFloat
        let contentTop, contentBottom: CGFloat
    }

    static let table: [PetState: Metrics] = [
        .agent:  Metrics(width: 380, height: 291, eyeDistance: 90.7, eyeX: 147.7, eyeY: 122.2, contentTop: 3,  contentBottom: 287),
        .surf:   Metrics(width: 380, height: 285, eyeDistance: 89.8, eyeX: 171.3, eyeY: 118.9, contentTop: 3,  contentBottom: 281),
        .chat:   Metrics(width: 380, height: 326, eyeDistance: 93.6, eyeX: 150.5, eyeY: 125.2, contentTop: 4,  contentBottom: 322),
        .study:  Metrics(width: 380, height: 316, eyeDistance: 91.2, eyeX: 145.3, eyeY: 127.4, contentTop: 3,  contentBottom: 312),
        .create: Metrics(width: 380, height: 296, eyeDistance: 78.1, eyeX: 176.3, eyeY: 118.7, contentTop: 11, contentBottom: 293),
        .chill:  Metrics(width: 380, height: 253, eyeDistance: 82.0, eyeX: 160.0, eyeY: 115.0, contentTop: 3,  contentBottom: 250),
    ]

    /// Frame (in island coordinates, y down from the top edge) for the cat view.
    /// - Parameters:
    ///   - strip: height of the collapsed strip (the notch/menu-bar height).
    ///   - eyeCenterX: horizontal position where the midpoint between the eyes should land.
    static func rect(pose: CatPose, imageSize: CGSize, strip: CGFloat, eyeCenterX: CGFloat) -> CGRect? {
        guard case let .form(state) = pose, let m = table[state],
              abs(imageSize.width - m.width) < 0.5, abs(imageSize.height - m.height) < 0.5,
              strip > 8 else { return nil }
        let margin: CGFloat = 0.5
        let budget = strip - margin * 2
        // Shared eye distance; a form whose body is unusually tall for its head is allowed
        // to be a touch smaller rather than losing its ears or cushion.
        let shared = budget * 0.29
        let fitsFully = budget * m.eyeDistance / (m.contentBottom - m.contentTop)
        let eye = min(shared, fitsFully)
        let s = eye / m.eyeDistance
        let above = (m.eyeY - m.contentTop) * s
        let below = (m.contentBottom - m.eyeY) * s
        let low = margin + above, high = strip - margin - below
        let eyeLine = min(max(strip * 0.39, low), max(low, high))
        let size = CGSize(width: m.width * s, height: m.height * s)
        return CGRect(x: eyeCenterX - m.eyeX * s, y: eyeLine - m.eyeY * s, width: size.width, height: size.height)
    }
}
