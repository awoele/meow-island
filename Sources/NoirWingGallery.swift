import AppKit
import SwiftUI

/// App icons ship with different amounts of transparent padding (Slack vs Messages),
/// so the same frame shows them at different visual sizes. This crops each icon to
/// its opaque content once, so every icon fills its frame the same way.
@MainActor
enum AppIconTrim {
    private static let cache: NSCache<NSImage, NSImage> = {
        let c = NSCache<NSImage, NSImage>(); c.countLimit = 96; return c
    }()

    static func image(_ icon: NSImage) -> NSImage {
        if let hit = cache.object(forKey: icon) { return hit }
        let result = trim(icon) ?? icon
        cache.setObject(result, forKey: icon)
        return result
    }

    private static func trim(_ icon: NSImage) -> NSImage? {
        let side = 256
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.clear.set()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return nil }
        let row = rep.bytesPerRow
        var minX = side, minY = side, maxX = -1, maxY = -1
        // Alpha above ~35% ignores the soft drop shadow macOS icons carry.
        for y in 0..<side {
            let base = y * row
            for x in 0..<side where data[base + x * 4 + 3] > 90 {
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
            }
        }
        guard maxX > minX, maxY > minY else { return nil }
        // Square crop around the content so the icon keeps its proportions.
        let w = maxX - minX + 1, h = maxY - minY + 1
        let edge = max(w, h)
        guard edge < side - 4 else { return icon }
        let cx = (minX + maxX) / 2, cy = (minY + maxY) / 2
        let x0 = max(0, min(side - edge, cx - edge / 2)), y0 = max(0, min(side - edge, cy - edge / 2))
        guard let cg = rep.cgImage?.cropping(to: CGRect(x: x0, y: y0, width: edge, height: edge)) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: edge, height: edge))
    }
}

/// Preview-only sheet: every look the collapsed right wing can take.
struct NoirWingGallery: View {
    let ctx: NoirPageContext
    private var s: CGFloat { ctx.scale }

    private struct Entry: Identifiable {
        let id: String
        let item: WingItem
        var corner: String? = nil
    }

    private var entries: [Entry] {
        let manus = ManusAppIcon.image
        let app = ctx.env.pet.appIcon
        let art = ctx.env.media.artwork
        let theme = ctx.env.pet.state.theme
        return [
            Entry(id: "Manus 等你确认", item: WingItem(kind: .manusWaiting, symbol: manus == nil ? "sparkles" : nil, icon: manus, tint: manusWaitTint, pulse: true)),
            Entry(id: "Manus 运行中", item: WingItem(kind: .manusRunning, symbol: manus == nil ? "sparkles" : nil, icon: manus, tint: manusBlue, spin: true)),
            Entry(id: "Manus 2 个任务", item: WingItem(kind: .manusRunning, symbol: manus == nil ? "sparkles" : nil, icon: manus, text: "2", tint: manusBlue, spin: true)),
            Entry(id: "语音对话中", item: WingItem(kind: .voice, symbol: "waveform", tint: meowMint, pulse: true)),
            Entry(id: "AI 思考中", item: WingItem(kind: .thinking, symbol: "sparkles", tint: meowLilac, spin: true)),
            Entry(id: "日程 12 分钟后", item: WingItem(kind: .meeting, symbol: "calendar", text: "12m", tint: meowAlert)),
            Entry(id: "日程马上开始", item: WingItem(kind: .meeting, symbol: "calendar", text: "2m", tint: meowAlert, pulse: true)),
            Entry(id: "专注剩 18 分", item: WingItem(kind: .focus, symbol: "timer", text: "18", tint: theme, progress: 0.42)),
            Entry(id: "免打扰", item: WingItem(kind: .quiet, symbol: "moon.stars.fill", tint: meowLilac)),
            Entry(id: "充电中", item: WingItem(kind: .battery, symbol: "battery.100percent.bolt", text: "64", tint: meowSage, progress: 0.64)),
            Entry(id: "低电量", item: WingItem(kind: .battery, symbol: "battery.25percent", text: "18", tint: meowAlert, progress: 0.18)),
            Entry(id: "正在播放", item: WingItem(kind: .music, symbol: art == nil ? "music.note" : nil, icon: art, tint: PetState.chill.theme)),
            Entry(id: "当前软件", item: WingItem(kind: .app, symbol: app == nil ? "app" : nil, icon: app, tint: theme)),
            Entry(id: "已暂停跟随", item: WingItem(kind: .app, symbol: app == nil ? "app" : nil, icon: app, tint: theme), corner: "pause.circle.fill"),
            Entry(id: "拖入文件", item: WingItem(kind: .app, symbol: "tray.and.arrow.down.fill", tint: Noir.text, pulse: true)),
        ]
    }

    var body: some View {
        let columns = Array(repeating: GridItem(.fixed(92 * s), spacing: 9 * s), count: 5)
        LazyVGrid(columns: columns, alignment: .center, spacing: 10 * s) {
            ForEach(entries) { entry in
                VStack(spacing: 5 * s) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11 * s, style: .continuous).fill(Color.black)
                            .overlay(RoundedRectangle(cornerRadius: 11 * s, style: .continuous).stroke(Noir.hairline, lineWidth: 1))
                        WingView(item: entry.item, scale: s, height: 32)
                        if let corner = entry.corner {
                            Image(systemName: corner)
                                .font(.system(size: 8 * s, weight: .bold)).foregroundStyle(Noir.secondary)
                                .background(Circle().fill(Color.black))
                                .offset(x: 26 * s, y: 9 * s)
                        }
                    }
                    .frame(width: 92 * s, height: 40 * s)
                    Text(entry.id).font(Noir.micro(s)).foregroundStyle(Noir.secondary).noirLines()
                }
            }
        }
        .frame(width: ctx.size.width, height: ctx.size.height, alignment: .center)
    }
}
