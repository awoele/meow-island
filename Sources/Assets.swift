import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Decoded frames for one pet state. APNG, GIF and still images are supported through ImageIO.
final class PetAnimation: @unchecked Sendable {
    let id = UUID()
    let frames: [CGImage]
    let delays: [Double]
    let total: Double

    var isStatic: Bool { frames.count <= 1 }

    init?(frames: [CGImage], delays: [Double]) {
        guard !frames.isEmpty else { return nil }
        self.frames = frames
        self.delays = delays
        self.total = delays.reduce(0, +)
    }

    func frame(at time: TimeInterval) -> CGImage {
        guard frames.count > 1, total > 0 else { return frames[0] }
        var position = time.truncatingRemainder(dividingBy: total)
        if position < 0 { position += total }
        for (index, delay) in delays.enumerated() {
            if position < delay { return frames[index] }
            position -= delay
        }
        return frames[frames.count - 1]
    }

    static func load(from url: URL) -> PetAnimation? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        if count == 1 {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 900,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ] as CFDictionary
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
            return PetAnimation(frames: [image], delays: [1])
        }

        var frames: [CGImage] = []
        var delays: [Double] = []
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        for index in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, options) else { continue }
            frames.append(image)
            delays.append(frameDelay(source, index))
        }
        return PetAnimation(frames: frames, delays: delays)
    }

    private static func frameDelay(_ source: CGImageSource, _ index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        var value: Double?
        if let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            value = (png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double) ?? (png[kCGImagePropertyAPNGDelayTime] as? Double)
        } else if let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            value = (gif[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? (gif[kCGImagePropertyGIFDelayTime] as? Double)
        }
        guard let value, value >= 0.02 else { return 1.0 / 12.0 }
        return value
    }
}

enum ImportError: LocalizedError {
    case unreadable, noSubject, writeFailed

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "无法读取这张图片，请换一张 JPG、PNG 或 HEIC 照片。"
        case .noSubject:
            return "没有识别到明显的小猫主体。可以关闭「自动去背景」后重新导入，或使用已经抠好的透明 PNG。"
        case .writeFailed:
            return "保存图片失败，请检查磁盘空间后重试。"
        }
    }
}

@MainActor
final class AssetStore: ObservableObject {
    @Published var revision = 0
    let directory: URL
    private var thumbnails: [String: CGImage] = [:]

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("MeowIsland/MyCat", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var baseURL: URL { directory.appendingPathComponent("base.png") }
    var hasBase: Bool { FileManager.default.fileExists(atPath: baseURL.path) }

    func overrideURL(for state: PetState) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let legacy: [PetState: [String]] = [.study: ["coding", "reading"], .create: ["creative"], .chill: ["daily", "music"]]
        let names = Set([state.rawValue] + (legacy[state] ?? []))
        return files.first { names.contains(String($0.deletingPathExtension().lastPathComponent.dropFirst("state-".count))) && $0.lastPathComponent.hasPrefix("state-") }
    }

    func builtInURL(for state: PetState) -> URL? {
        Bundle.main.url(forResource: state.rawValue, withExtension: "png", subdirectory: "Characters/Gongzhu")
    }

    func resolvedURL(for state: PetState, custom: Bool) -> URL? {
        if custom {
            if let url = overrideURL(for: state) { return url }
            if hasBase { return baseURL }
        }
        return builtInURL(for: state)
    }

    func builtInURL(for pose: CatPose) -> URL? {
        Bundle.main.url(forResource: pose.resource, withExtension: "png", subdirectory: "Characters/Gongzhu")
    }

    /// Special poses use Gongzhu's built-in animations; imported cats keep their own art and get a small badge.
    func resolvedURL(for pose: CatPose, custom: Bool) -> URL? {
        if case let .form(state) = pose { return resolvedURL(for: state, custom: custom) }
        if custom, let url = overrideURL(for: .chill) ?? (hasBase ? baseURL : nil) { return url }
        return builtInURL(for: pose) ?? builtInURL(for: CatPose.base)
    }

    func badge(for pose: CatPose, custom: Bool) -> String? {
        switch pose {
        case let .form(state): return usesCustomArt(for: state, custom: custom) ? state.symbol : nil
        default: return custom && hasBase ? pose.badgeSymbol : nil
        }
    }

    func usesCustomArt(for state: PetState, custom: Bool) -> Bool {
        custom && (overrideURL(for: state) != nil || hasBase)
    }

    func thumbnail(for state: PetState, custom: Bool) -> CGImage? {
        guard let url = resolvedURL(for: state, custom: custom) else { return nil }
        let key = "\(url.path)#\(revision)"
        if let cached = thumbnails[key] { return cached }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 260,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        thumbnails[key] = image
        return image
    }

    func importBase(from url: URL, cutout: Bool) async throws {
        let destination = baseURL
        try await Task.detached(priority: .userInitiated) {
            try ImageTools.makeSticker(from: url, cutout: cutout, to: destination)
        }.value
        bump()
    }

    func importOverride(for state: PetState, from url: URL) throws {
        if let old = overrideURL(for: state) { try? FileManager.default.removeItem(at: old) }
        let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension.lowercased()
        let destination = directory.appendingPathComponent("state-\(state.rawValue).\(ext)")
        try FileManager.default.copyItem(at: url, to: destination)
        bump()
    }

    func removeOverride(for state: PetState) {
        if let url = overrideURL(for: state) { try? FileManager.default.removeItem(at: url) }
        bump()
    }

    func removeAll() {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files { try? FileManager.default.removeItem(at: file) }
        bump()
    }

    private func bump() {
        thumbnails.removeAll()
        revision += 1
    }
}

enum ImageTools {
    static func makeSticker(from url: URL, cutout: Bool, to destination: URL) throws {
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            throw ImportError.unreadable
        }
        let output = cutout ? try removeBackground(image) : image
        try writePNG(output, to: destination)
    }

    /// Uses Apple's on-device foreground instance mask. Nothing leaves the Mac.
    static func removeBackground(_ image: CGImage) throws -> CGImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ImportError.noSubject
        }
        let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true)
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let output = CIContext().createCGImage(ciImage, from: ciImage.extent) else {
            throw ImportError.noSubject
        }
        return output
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        let temporary = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".png")
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ImportError.writeFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImportError.writeFailed }
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        try FileManager.default.moveItem(at: temporary, to: url)
    }
}
