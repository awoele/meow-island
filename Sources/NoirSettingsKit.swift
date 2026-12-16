import AppKit
import SwiftUI

// Shared, fixed-size settings primitives. Settings never resize the window.
struct NoirSettingsButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Noir.caption(1))
            .lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Noir.fillHover))
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.35)
    }
}

struct NoirSettingsFieldStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration
            .textFieldStyle(.plain)
            .font(Noir.body(1)).foregroundStyle(Noir.text)
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Noir.canvas))
    }
}

struct NoirSettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(Noir.caption(1)).foregroundStyle(Noir.tertiary)
                .lineLimit(1).truncationMode(.tail).padding(.leading, 3)
            VStack(alignment: .leading, spacing: 6, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Noir.fill))
        }
    }
}

struct NoirSettingsNote: View {
    let text: String
    var lines = 1
    var full: String? = nil
    var body: some View {
        Text(text).font(Noir.caption(1)).foregroundStyle(Noir.tertiary)
            .lineLimit(lines).truncationMode(.tail)
            .help(full ?? text)
    }
}

struct NoirSettingsMessage: View {
    let text: String
    var color = Noir.secondary
    var body: some View {
        Text(text).font(Noir.callout(1)).foregroundStyle(color)
            .lineLimit(1).truncationMode(.tail).help(text)
    }
}

func noirSettingsPage<T>(_ values: [T], page: Int, size: Int) -> [T] {
    let start = min(max(0, page), max(0, (values.count - 1) / size)) * size
    return Array(values.dropFirst(start).prefix(size))
}

struct NoirSettingsPager: View {
    @Binding var page: Int
    let count: Int
    let size: Int
    var unit = "项"
    private var pages: Int { max(1, (count + size - 1) / size) }
    private var current: Int { min(max(0, page), pages - 1) }
    var body: some View {
        HStack(spacing: 5) {
            Text("共 \(count) \(unit)").foregroundStyle(Noir.tertiary)
            Spacer(minLength: 4)
            Text("上一页").foregroundStyle(Noir.tertiary)
            NoirIconButton(symbol: "chevron.left", size: 22, glyph: 10, tint: Noir.rim, help: "上一页") { page = max(0, current - 1) }
                .disabled(current == 0).opacity(current == 0 ? 0.35 : 1)
            Text("\(current + 1)/\(pages)").monospacedDigit().foregroundStyle(Noir.secondary).frame(minWidth: 30)
            NoirIconButton(symbol: "chevron.right", size: 22, glyph: 10, tint: Noir.rim, help: "下一页") { page = min(pages - 1, current + 1) }
                .disabled(current == pages - 1).opacity(current == pages - 1 ? 0.35 : 1)
            Text("下一页").foregroundStyle(Noir.tertiary)
        }
        .font(Noir.caption(1)).frame(height: 22)
        .onChange(of: count) { _, _ in page = current }
    }
}

struct NoirSettingsSidebarItem: View {
    let title: String
    let symbol: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Capsule().fill(selected ? Noir.rim : .clear).frame(width: 3, height: 14)
                Image(systemName: symbol).font(.system(size: 13, weight: .medium)).frame(width: 17)
                Text(title).font(Noir.callout(1)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .foregroundStyle(selected ? Noir.text : (hover ? Noir.secondary : Noir.tertiary))
            .padding(.horizontal, 9).frame(height: 34)
            .background(Capsule().fill(selected || hover ? Noir.fillHover : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(NoirPressStyle()).onHover { hover = $0 }
    }
}

// A real editable NSTextView, deliberately hosted directly, with bounded pages.
// Pagination is based on AppKit glyph layout, so newlines, emoji and long words
// are reachable without clipping, auto-shrinking, or adding a scrolling ancestor.
struct NoirSettingsPagedEditor: View {
    @Binding var text: String
    @State private var page = 0
    var body: some View {
        GeometryReader { geometry in
            let ranges = NoirSettingsTextPages.ranges(text, width: geometry.size.width - 12)
            let current = min(page, ranges.count - 1)
            VStack(spacing: 3) {
                NoirSettingsTextView(text: $text, page: $page, ranges: ranges, current: current)
                    .frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Noir.canvas))
                NoirSettingsPager(page: $page, count: ranges.count, size: 1, unit: "页")
            }
        }.frame(height: 79)
    }
}

private enum NoirSettingsTextPages {
    static func ranges(_ text: String, width: CGFloat) -> [NSRange] {
        let source = text as NSString
        guard source.length > 0 else { return [NSRange(location: 0, length: 0)] }
        var result: [NSRange] = []
        var location = 0
        while location < source.length {
            let storage = NSTextStorage(string: source.substring(from: location), attributes: [.font: NSFont.systemFont(ofSize: 12)])
            let manager = NSLayoutManager()
            let container = NSTextContainer(containerSize: NSSize(width: max(20, width), height: 42))
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byWordWrapping
            manager.addTextContainer(container)
            storage.addLayoutManager(manager)
            let glyphs = manager.glyphRange(for: container)
            var length = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil).length
            if length == 0 { length = source.rangeOfComposedCharacterSequence(at: location).length }
            length = min(length, source.length - location)
            result.append(NSRange(location: location, length: length))
            location += length
        }
        return result
    }
}

private struct NoirSettingsTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var page: Int
    let ranges: [NSRange]
    let current: Int
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.isRichText = false
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.font = .systemFont(ofSize: 12)
        view.textColor = NSColor(white: 0.96, alpha: 1)
        view.insertionPointColor = NSColor(red: 0.40, green: 0.60, blue: 1, alpha: 1)
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 6, height: 6)
        view.textContainer?.lineFragmentPadding = 0
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.autoresizingMask = [.width]
        view.delegate = context.coordinator
        return view
    }
    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        let range = ranges[current]
        let value = (text as NSString).substring(with: range)
        if view.string != value {
            let selection = view.selectedRange()
            view.string = value
            view.setSelectedRange(NSRange(location: min(selection.location, (value as NSString).length), length: 0))
        }
        view.textContainer?.containerSize = NSSize(width: max(20, view.bounds.width - 12), height: 42)
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        context.coordinator.range = range
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoirSettingsTextView
        var range = NSRange(location: 0, length: 0)
        init(_ parent: NoirSettingsTextView) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            let source = parent.text as NSString
            guard NSMaxRange(range) <= source.length else { return }
            let caret = range.location + view.selectedRange().location
            let updated = source.replacingCharacters(in: range, with: view.string)
            range.length = (view.string as NSString).length
            parent.text = updated
            let pages = NoirSettingsTextPages.ranges(updated, width: view.bounds.width - 12)
            let index = pages.firstIndex(where: { caret < NSMaxRange($0) }) ?? (pages.count - 1)
            parent.page = index
            let offset = min(max(0, caret - pages[index].location), pages[index].length)
            DispatchQueue.main.async { [weak view] in view?.setSelectedRange(NSRange(location: offset, length: 0)) }
        }
    }
}
