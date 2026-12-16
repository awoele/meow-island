import AppKit

/// Identity-preserving rig. Every visible cat pixel comes from the existing
/// Gongzhu APNG. No replacement character, recolouring or generated face.
enum GongzhuOriginalRig {
    struct Profile {
        var headBottom: CGFloat
        var pivot: CGPoint
        var leftEar: [CGPoint]
        var rightEar: [CGPoint]
        var leftEarPivot: CGPoint
        var rightEarPivot: CGPoint
        var eyes: [CGRect]
        var paw: CGRect?
        var tail: [CGPoint]
        var tailPivot: CGPoint
    }

    static func draw(in c: CGContext, bounds: CGRect, frame f: PetRigFrame,
                     animation: PetAnimation, pose: CatPose, time: Double,
                     playing: Bool, compact: Bool) {
        let w = CGFloat(animation.frames[0].width), h = CGFloat(animation.frames[0].height)
        let profile = profileFor(pose, width: w, height: h)
        let gazeActive = abs(f.gaze.x) + abs(f.gaze.y) > 0.035
        let active = f.reaction != .idle || gazeActive
        // Original APNG motion remains intact when not directly interacting.
        let image = active ? animation.frames[0] : animation.frame(at: playing ? time : 0)
        c.saveGState(); defer { c.restoreGState() }
        c.interpolationQuality = .high
        if compact {
            // Collapsed: the whole cat, fitted to the menu-bar height.
            let k = min(bounds.width / w, bounds.height / h)
            c.translateBy(x: (bounds.width - w * k) / 2, y: (bounds.height - h * k) / 2)
            c.scaleBy(x: k, y: k)
        } else {
            let k = min(bounds.width / w, bounds.height / h)
            c.translateBy(x: (bounds.width - w * k) / 2, y: (bounds.height - h * k) / 2)
            c.scaleBy(x: k, y: k)
        }
        if !active { drawImage(c, image, rect: CGRect(x: 0, y: 0, width: w, height: h)); return }

        // Body excludes the separately controlled tail and front paw. A small
        // neck overlap prevents transparent cracks during a gentle head turn.
        c.saveGState()
        c.addRect(CGRect(x: 0, y: profile.headBottom - 12, width: w, height: h - profile.headBottom + 12))
        if !profile.tail.isEmpty { c.addPath(polygon(profile.tail)) }
        if let paw = profile.paw { c.addRect(paw) }
        c.clip(using: .evenOdd)
        drawImage(c, image, rect: CGRect(x: 0, y: 0, width: w, height: h))
        c.restoreGState()

        if !profile.tail.isEmpty {
            transformed(c, pivot: profile.tailPivot, degrees: f.tail * 0.35) {
                clippedImage(c, image, path: polygon(profile.tail))
            }
        }
        if let paw = profile.paw {
            c.saveGState()
            c.translateBy(x: 0, y: -f.pawLift * h * 0.052)
            transformed(c, pivot: CGPoint(x: paw.midX, y: paw.minY), degrees: f.pawLift * -5) {
                clippedImage(c, image, path: CGPath(rect: paw, transform: nil))
            }
            c.restoreGState()
        }

        c.saveGState()
        c.translateBy(x: 0, y: f.headY * 0.3)
        transformed(c, pivot: profile.pivot, degrees: f.headTilt * 0.45) {
            c.saveGState()
            c.addRect(CGRect(x: 0, y: 0, width: w, height: profile.headBottom))
            if !profile.leftEar.isEmpty { c.addPath(polygon(profile.leftEar)) }
            if !profile.rightEar.isEmpty { c.addPath(polygon(profile.rightEar)) }
            c.clip(using: .evenOdd)
            drawImage(c, image, rect: CGRect(x: 0, y: 0, width: w, height: h))
            c.restoreGState()
            for (points, pivot, angle) in [(profile.leftEar, profile.leftEarPivot, f.leftEar), (profile.rightEar, profile.rightEarPivot, f.rightEar)] where !points.isEmpty {
                transformed(c, pivot: pivot, degrees: angle * 0.42) {
                    clippedImage(c, image, path: polygon(points))
                }
            }
            for eye in profile.eyes { drawEye(c, image: image, rect: eye, gaze: f.gaze, openness: f.eyeOpen) }
        }
        c.restoreGState()
        if f.reaction == .offering || f.reaction == .caught {
            // A small neutral document is a feedback prop, never a new cat asset.
            let r = CGRect(x: profile.pivot.x + w * 0.13, y: profile.headBottom + 5, width: 17, height: 22)
            c.setFillColor(NSColor(calibratedWhite: 0.85, alpha: 0.9).cgColor)
            c.addPath(CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil)); c.fillPath()
            c.setStrokeColor(NSColor(calibratedWhite: 0.3, alpha: 1).cgColor); c.setLineWidth(1)
            for y in [r.minY + 6, r.minY + 10, r.minY + 14] { c.move(to: CGPoint(x: r.minX + 4, y: y)); c.addLine(to: CGPoint(x: r.maxX - 4, y: y)) }
            c.strokePath()
        }
    }

    private static func profileFor(_ pose: CatPose, width w: CGFloat, height h: CGFloat) -> Profile {
        // Coordinates refer to original, unmodified first-frame pixels.
        if pose == .base {
            return Profile(headBottom: 188, pivot: CGPoint(x: 130, y: 177),
                leftEar: pts([52,28, 76,29, 101,69, 83,91, 54,101]),
                rightEar: pts([160,64, 190,29, 208,29, 209,102, 180,89]),
                leftEarPivot: CGPoint(x: 76,y: 87), rightEarPivot: CGPoint(x: 185,y: 88),
                eyes: [CGRect(x: 80,y: 104,width: 31,height: 29), CGRect(x: 149,y: 104,width: 31,height: 29)],
                paw: CGRect(x: 129,y: 266,width: 43,height: 34),
                tail: pts([197,202, 239,202, 239,289, 174,289, 174,274, 190,250]),
                tailPivot: CGPoint(x: 181,y: 279))
        }
        if false {
            return Profile(headBottom: 183, pivot: CGPoint(x: 143,y: 171),
                leftEar: pts([59,19, 85,19, 123,63, 98,88, 60,99]),
                rightEar: pts([170,59, 204,18, 229,20, 231,101, 204,91]),
                leftEarPivot: CGPoint(x: 87,y: 86), rightEarPivot: CGPoint(x: 208,y: 85),
                eyes: [CGRect(x: 90,y: 110,width: 32,height: 31),CGRect(x: 169,y: 110,width: 32,height: 31)],
                paw: CGRect(x: 207,y: 209,width: 27,height: 35),
                tail: pts([249,144, 301,144, 301,248, 237,248, 242,207]),
                tailPivot: CGPoint(x: 245,y: 241))
        }
        // Other original software/special poses retain their exact whole-body
        // art and props. Their head can nod without repainting a different cat.
        let split = h * (pose == .form(.chill) ? 0.62 : 0.59)
        return Profile(headBottom: split, pivot: CGPoint(x: w * 0.42,y: split - 10),
            leftEar: [],rightEar: [],leftEarPivot: .zero,rightEarPivot: .zero,
            eyes: [],paw: nil,tail: [],tailPivot: .zero)
    }

    private static func drawEye(_ c: CGContext, image: CGImage, rect: CGRect, gaze: CGPoint, openness: CGFloat) {
        guard let crop = image.cropping(to: rect.integral) else { return }
        c.saveGState(); defer { c.restoreGState() }
        let clip = CGPath(ellipseIn: rect, transform: nil)
        c.addPath(clip); c.clip()
        // Retain the complete original eye; do not synthesize missing eyelids.
        // Only translate the original iris/pupil texture inside its original outline.
        let r = rect.offsetBy(dx: gaze.x * 1.6, dy: gaze.y * 0.8)
        drawImage(c, crop, rect: r)
    }

    private static func drawImage(_ c: CGContext,_ image: CGImage,rect: CGRect) {
        c.saveGState();c.translateBy(x: rect.minX,y: rect.maxY);c.scaleBy(x: 1,y: -1)
        c.draw(image,in: CGRect(origin: .zero,size: rect.size));c.restoreGState()
    }
    private static func clippedImage(_ c: CGContext,_ image: CGImage,path: CGPath) {
        c.saveGState();c.addPath(path);c.clip()
        drawImage(c,image,rect: CGRect(x: 0,y: 0,width: image.width,height: image.height));c.restoreGState()
    }
    private static func transformed(_ c: CGContext,pivot: CGPoint,degrees: CGFloat,_ body: () -> Void) {
        c.saveGState();c.translateBy(x: pivot.x,y: pivot.y);c.rotate(by: degrees * .pi / 180);c.translateBy(x: -pivot.x,y: -pivot.y)
        body();c.restoreGState()
    }
    private static func pts(_ numbers: [CGFloat]) -> [CGPoint] { stride(from: 0,to: numbers.count,by: 2).map {CGPoint(x: numbers[$0],y: numbers[$0+1])} }
    private static func polygon(_ points: [CGPoint]) -> CGPath {
        let p=CGMutablePath();guard let first=points.first else {return p};p.move(to:first);for point in points.dropFirst(){p.addLine(to:point)};p.closeSubpath();return p
    }
}
