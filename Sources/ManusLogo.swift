import AppKit
import SwiftUI

/// Official Manus mark as a one-colour template, lifted from the installed Manus app icon
/// (white hand on a dark tile): bright pixels become the mark, the tile disappears.
@MainActor
enum ManusLogo {
    static let template: NSImage? = {
        guard let icon = ManusAppIcon.image else { return nil }
        let side = 256
        guard let src = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32),
              let ctx = NSGraphicsContext(bitmapImageRep: src),
              let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: side * 4, bitsPerPixel: 32),
              let a = src.bitmapData, let b = out.bitmapData else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSColor.clear.set(); NSRect(x: 0, y: 0, width: side, height: side).fill()
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var minX = side, minY = side, maxX = -1, maxY = -1
        // Only the middle of the tile: its glossy rim is bright too and is not part of the mark.
        let inset = side * 19 / 100
        for y in 0..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4
                if x < inset || y < inset || x >= side - inset || y >= side - inset {
                    b[i] = 0; b[i + 1] = 0; b[i + 2] = 0; b[i + 3] = 0; continue
                }
                let alpha = Double(a[i + 3]) / 255
                // Premultiplied → un-premultiply before measuring brightness.
                let r = alpha > 0 ? Double(a[i]) / 255 / alpha : 0
                let g = alpha > 0 ? Double(a[i + 1]) / 255 / alpha : 0
                let bl = alpha > 0 ? Double(a[i + 2]) / 255 / alpha : 0
                let lum = 0.299 * r + 0.587 * g + 0.114 * bl
                let k = min(1, max(0, (lum - 0.5) / 0.35)) * alpha
                let v = UInt8(k * 255)
                b[i] = v; b[i + 1] = v; b[i + 2] = v; b[i + 3] = v   // premultiplied white
                if v > 60 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
            }
        }
        guard maxX > minX, maxY > minY, let cg = out.cgImage else { return nil }
        let edge = max(maxX - minX, maxY - minY) + 4
        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
        let x0 = max(0, min(side - edge, cx - edge / 2)), y0 = max(0, min(side - edge, cy - edge / 2))
        guard let crop = cg.cropping(to: CGRect(x: x0, y: y0, width: edge, height: edge)) else { return nil }
        let image = NSImage(cgImage: crop, size: NSSize(width: edge, height: edge))
        image.isTemplate = true
        return image
    }()
}

/// The Manus mark in any colour; falls back to a sparkle if Manus is not installed.
struct ManusLogoMark: View {
    var color: Color = Noir.text
    var body: some View {
        if let logo = ManusLogo.template {
            Image(nsImage: logo).renderingMode(.template).resizable().interpolation(.high).scaledToFit()
                .foregroundStyle(color)
        } else {
            Image(systemName: "sparkles").resizable().scaledToFit().foregroundStyle(color)
        }
    }
}
