@preconcurrency import AppKit
import MushroomSweeperCore

/// Draws Teemo's speech bubble from `SpeechBubble.png`.
///
/// The art is pixel art, so it is never scaled to fit the text as a whole — that would thin the
/// border on short lines and fatten it on long ones. Instead the rounded box is nine-sliced at a
/// fixed scale, leaving the stepped corners untouched while only the flat edges stretch, and the
/// tail is drawn as its own unscaled piece below the box.
@MainActor
enum SpeechBubbleArt {
    static let image = Bundle.module.url(forResource: "SpeechBubble", withExtension: "png")
        .flatMap(NSImage.init(contentsOf:))

    /// Measured from the asset: the box occupies everything above the tail, and the tail hangs
    /// off the bottom border right of centre. Both are in image pixels, bottom-left origin.
    private static let bodySource = CGRect(x: 0, y: 72, width: 751, height: 474)

    /// The tail piece deliberately includes the 14px of bottom border above it, because the
    /// border carries the gap the tail opens into the bubble. Drawing them as one piece,
    /// overlapping the box, punches that gap wherever the tail actually ends up.
    private static let tailSource = CGRect(x: 470, y: 0, width: 70, height: 86)
    private static let borderThickness: CGFloat = 14

    /// Covers the full stepped-corner pattern, so only straight edges ever stretch.
    private static let sourceInset: CGFloat = 56

    /// The stretched slices are sampled from these narrow strips rather than from the whole
    /// span between the corners. The full span contains the tail's gap, and stretching that
    /// would drag the gap to a different place for every bubble width.
    private static let horizontalStretchStrip = (origin: CGFloat(200), length: CGFloat(8))
    private static let verticalStretchStrip = (origin: CGFloat(250), length: CGFloat(8))

    /// How much of the source pixel grid a point is worth. Sets border weight everywhere, and
    /// with it the size of the stepped corners and the tail, so the art stays on one pixel grid.
    private static let scale: CGFloat = 0.21

    static var capInset: CGFloat { sourceInset * scale }
    /// Across the base where it meets the box.
    static var tailBreadth: CGFloat { tailSource.width * scale }
    /// How far it sticks out past the box — the overlapping border part does not count.
    static var tailProtrusion: CGFloat { (tailSource.height - borderThickness) * scale }

    /// Where the tail sits across the box in the source art. Reproduced so the bubble keeps the
    /// off-centre tail the asset was drawn with.
    static let tailPositionRatio: CGFloat = 0.66

    /// The art only draws a tail hanging downwards, so the side tails are that same piece turned
    /// a quarter turn about where it meets the box. Rotating the context rather than the image
    /// keeps one source of truth for the shape and its overlap with the border.
    private static func rotation(for tail: SpeechTail) -> CGFloat {
        switch tail {
        case .bottom: 0
        case .right: 90
        case .left: -90
        }
    }

    static func draw(body: CGRect, tailAttachment: CGPoint, tail: SpeechTail, alpha: CGFloat) {
        guard let image else { return }
        let context = NSGraphicsContext.current
        let previous = context?.imageInterpolation
        // Nearest-neighbour: the whole point of this asset is hard pixel edges.
        context?.imageInterpolation = .none
        defer { if let previous { context?.imageInterpolation = previous } }

        drawNineSlice(image: image, source: bodySource, destination: body, alpha: alpha)

        context?.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: tailAttachment.x, yBy: tailAttachment.y)
        transform.rotate(byDegrees: rotation(for: tail))
        transform.concat()
        // Drawn in the rotated frame exactly as the downward tail: straddling the origin, and
        // reaching `borderThickness` back over the box so its border segment lands on the box's
        // and punches the gap the tail opens into.
        image.draw(
            in: CGRect(
                x: -tailBreadth / 2,
                y: -tailProtrusion,
                width: tailBreadth,
                height: tailSource.height * scale
            ),
            from: tailSource,
            operation: .sourceOver,
            fraction: alpha
        )
        context?.restoreGraphicsState()
    }

    private static func drawNineSlice(image: NSImage, source: CGRect, destination: CGRect, alpha: CGFloat) {
        let s = sourceInset
        let d = capInset
        // Each band is a source span paired with the destination span it fills. The corner bands
        // map 1:1 at `scale`; the middle bands take a narrow uniform strip and stretch it.
        let columns: [(from: CGFloat, width: CGFloat, into: CGFloat, intoWidth: CGFloat)] = [
            (source.minX, s, destination.minX, d),
            (source.minX + horizontalStretchStrip.origin, horizontalStretchStrip.length,
             destination.minX + d, destination.width - d * 2),
            (source.maxX - s, s, destination.maxX - d, d),
        ]
        let rows: [(from: CGFloat, height: CGFloat, into: CGFloat, intoHeight: CGFloat)] = [
            (source.minY, s, destination.minY, d),
            (source.minY + verticalStretchStrip.origin, verticalStretchStrip.length,
             destination.minY + d, destination.height - d * 2),
            (source.maxY - s, s, destination.maxY - d, d),
        ]

        for row in rows {
            for column in columns {
                let from = CGRect(x: column.from, y: row.from, width: column.width, height: row.height)
                let into = CGRect(x: column.into, y: row.into, width: column.intoWidth, height: row.intoHeight)
                guard into.width > 0, into.height > 0 else { continue }
                image.draw(in: into, from: from, operation: .sourceOver, fraction: alpha)
            }
        }
    }
}

/// The measured placement of one bubble, in view space.
@MainActor
struct SpeechBubbleLayout {
    var body: CGRect
    /// Where the tail meets the box, on whichever edge it hangs off.
    var tailAttachment: CGPoint
    var tail: SpeechTail
    var text: NSAttributedString
    var textRect: CGRect

    /// Everything the bubble paints, for dirty-rect invalidation.
    var boundingRect: CGRect {
        let breadth = SpeechBubbleArt.tailBreadth
        let out = SpeechBubbleArt.tailProtrusion
        let tailRect = switch tail {
        case .bottom:
            CGRect(x: tailAttachment.x - breadth / 2, y: tailAttachment.y - out, width: breadth, height: out)
        case .right:
            CGRect(x: tailAttachment.x, y: tailAttachment.y - breadth / 2, width: out, height: breadth)
        case .left:
            CGRect(x: tailAttachment.x - out, y: tailAttachment.y - breadth / 2, width: out, height: breadth)
        }
        // A point of slack: the rotated edges can land just off the pixel grid.
        return body.union(tailRect).insetBy(dx: -1, dy: -1)
    }

    private static let maxTextWidth: CGFloat = 300
    /// Clears the stepped corners so no glyph collides with the border.
    private static let horizontalPadding: CGFloat = 26
    private static let topPadding: CGFloat = 20
    private static let bottomPadding: CGFloat = 22
    private static let minimumBodyWidth: CGFloat = 140

    private static let attributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.lineSpacing = 2
        return [
            .font: NSFont.boldSystemFont(ofSize: 14),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph,
        ]
    }()

    /// Lays a bubble out with its tail reaching for `anchor` from the side `tail` names.
    init(text string: String, anchor: CGPoint, tail: SpeechTail, bounds: CGRect) {
        let text = NSAttributedString(string: string, attributes: Self.attributes)
        let measured = text.boundingRect(
            with: CGSize(width: Self.maxTextWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let textSize = CGSize(width: ceil(measured.width), height: ceil(measured.height))

        let bodyWidth = max(Self.minimumBodyWidth, textSize.width + Self.horizontalPadding * 2)
        let bodyHeight = max(
            SpeechBubbleArt.capInset * 2,
            textSize.height + Self.topPadding + Self.bottomPadding
        )
        let breadth = SpeechBubbleArt.tailBreadth
        let out = SpeechBubbleArt.tailProtrusion

        // The tail's place along the bottom edge is fixed, following the source art rather than
        // sitting dead centre. Deriving it from the box alone — never from the anchor — is what
        // keeps the bubble rigid: were the box ever held back, the tail would travel with it
        // instead of sliding along the underside, which reads as the tail moving on its own.
        let bottomOffset = min(
            max(bodyWidth * SpeechBubbleArt.tailPositionRatio - breadth / 2, SpeechBubbleArt.capInset),
            bodyWidth - SpeechBubbleArt.capInset - breadth
        )

        // The tail tip sits on the anchor and the box hangs off it, on whichever side the tail
        // reaches from. A side tail centres the box on the anchor instead, since there is no
        // equivalent of the art's off-centre placement to honour along a vertical edge.
        //
        // The horizontal placement is never clamped, so the bubble stays welded to Teemo. Pinning
        // it inside the screen instead would leave it hanging motionless beside him for the whole
        // walk-on, which reads far worse than the edge of a bubble briefly leaving the screen —
        // and he only gets near an edge while entering or leaving in the first place.
        let origin: CGPoint = switch tail {
        case .bottom: CGPoint(x: anchor.x - breadth / 2 - bottomOffset, y: anchor.y + out)
        case .right: CGPoint(x: anchor.x - out - bodyWidth, y: anchor.y - bodyHeight / 2)
        case .left: CGPoint(x: anchor.x + out, y: anchor.y - bodyHeight / 2)
        }
        // Vertically it is clamped, because overflowing the top would cut the text off. The tail
        // then reaches further into Teemo, which stays legible as him speaking.
        let bodyY = min(origin.y, bounds.maxY - bodyHeight - 8)

        let body = CGRect(x: origin.x, y: bodyY, width: bodyWidth, height: bodyHeight)
        self.body = body
        self.tail = tail
        self.tailAttachment = switch tail {
        case .bottom: CGPoint(x: body.minX + bottomOffset + breadth / 2, y: body.minY)
        case .right: CGPoint(x: body.maxX, y: body.midY)
        case .left: CGPoint(x: body.minX, y: body.midY)
        }
        self.text = text
        self.textRect = CGRect(
            x: body.minX + Self.horizontalPadding,
            y: body.maxY - Self.topPadding - textSize.height,
            width: body.width - Self.horizontalPadding * 2,
            height: textSize.height
        )
    }

    func draw(alpha: CGFloat) {
        SpeechBubbleArt.draw(body: body, tailAttachment: tailAttachment, tail: tail, alpha: alpha)
        if alpha >= 1 {
            text.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
        } else {
            NSGraphicsContext.current?.saveGraphicsState()
            // Fading the glyphs with the bubble keeps the two from separating mid-fade.
            NSGraphicsContext.current?.cgContext.setAlpha(alpha)
            text.draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading])
            NSGraphicsContext.current?.restoreGraphicsState()
        }
    }
}
