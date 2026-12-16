import SwiftUI

extension IslandPage {
    var accent: Color {
        switch self {
        case .cat: return meowCoral
        case .music: return moodPink
        case .tools: return manusBlue
        case .manus: return meowLilac
        case .focus: return meowMint
        case .today: return fishOrange
        }
    }
}

struct PageNavButton: View {
    let page: IslandPage
    let selected: Bool
    let hasBadge: Bool
    let scale: CGFloat
    let namespace: Namespace.ID
    let reducedMotion: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: page.symbol)
                .font(.system(size: 13 * scale, weight: selected ? .semibold : .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(page.accent.opacity(selected ? 1 : hover ? 0.92 : 0.72))
                .frame(width: 27 * scale, height: 30 * scale)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8 * scale)
                            .fill(page.accent.opacity(0.14))
                            .overlay { RoundedRectangle(cornerRadius: 8 * scale).stroke(page.accent.opacity(0.12), lineWidth: 0.5) }
                            .matchedGeometryEffect(id: "island-nav-selection", in: namespace)
                    } else {
                        RoundedRectangle(cornerRadius: 8 * scale).fill(meowIvory.opacity(hover ? 0.045 : 0))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if hasBadge { Circle().fill(page.accent).frame(width: 4 * scale, height: 4 * scale).offset(x: -3 * scale, y: 2 * scale) }
                }
                .contentShape(RoundedRectangle(cornerRadius: 8 * scale))
        }
        .buttonStyle(PressableStyle()).onHover { hover = $0 }
        .animation(.easeOut(duration: 0.16), value: hover)
        .animation(reducedMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.9), value: selected)
        .help(page.title).accessibilityLabel(page.title).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DeliveryCard: View {
    let delivery: TaskDelivery
    @ObservedObject var store: DeliveryStore
    let manus: ManusStore
    let scale: CGFloat
    let actions: IslandActions
    @State private var detailsOpen = false
    private var s: CGFloat { scale }
    var body: some View {
        VStack(alignment: .leading, spacing: 5 * s) {
            HStack(spacing: 6 * s) {
                Image(systemName: delivery.isVerifiedComplete ? "envelope.open.fill" : "envelope.badge")
                    .foregroundStyle(delivery.isVerifiedComplete ? meowLilac : fishOrange)
                Text(delivery.isVerifiedComplete ? "公主递来的成果" : "成果状态核实中")
                    .font(.system(size: 10.5 * s, weight: .semibold)).foregroundStyle(meowLilac)
                Spacer(minLength: 0)
                Button { store.dismiss(delivery.id) } label: { Image(systemName: "xmark").font(.system(size: 8 * s)).foregroundStyle(meowIvory.opacity(0.35)) }
                    .buttonStyle(.plain).help("收好这条成果")
            }
            Button { detailsOpen = true } label: {
                VStack(alignment: .leading, spacing: 4 * s) {
                    Text(delivery.title).font(.system(size: 12.5 * s, weight: .semibold)).foregroundStyle(meowIvory.opacity(0.95)).lineLimit(1)
                    Text(delivery.summary).font(.system(size: 11 * s)).foregroundStyle(meowIvory.opacity(0.6)).lineLimit(2).lineSpacing(2 * s)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            HStack(spacing: 12 * s) {
                if let link = delivery.links.first {
                    Button { actions.open(link.url) } label: { Label(String(link.title.prefix(18)), systemImage: "arrow.up.right") }
                } else if let url = delivery.taskURL {
                    Button { actions.open(url) } label: { Label("打开原任务", systemImage: "arrow.up.right") }
                }
                Button { detailsOpen = true } label: { Text("查看全部") }
                Spacer(minLength: 0)
                Button { store.refresh(delivery.taskID, api: manus.api) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(store.isLoading).help("重新核实状态并刷新临时成果链接")
            }.font(.system(size: 10 * s, weight: .medium)).buttonStyle(.plain).foregroundStyle(manusBlue).frame(height: 19 * s)
        }
        .padding(.leading, 10 * s)
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(LinearGradient(colors: [meowLilac, manusBlue.opacity(0.1)], startPoint: .top, endPoint: .bottom)).frame(width: 2 * s) }
        .popover(isPresented: $detailsOpen, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(delivery.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(meowIvory)
                Text(delivery.statusText).font(.system(size: 10)).foregroundStyle(delivery.isVerifiedComplete ? meowMint : fishOrange)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(delivery.summary).font(.system(size: 12)).lineSpacing(4).textSelection(.enabled)
                        ForEach(delivery.links) { link in
                            Button { actions.open(link.url) } label: { Label(link.title, systemImage: "arrow.up.right") }
                                .buttonStyle(.plain).foregroundStyle(manusBlue)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                if let error = store.lastError { Text(error).font(.system(size: 10)).foregroundStyle(fishOrange) }
                if let url = delivery.taskURL { Button("在 Manus 查看原任务") { actions.open(url) }.buttonStyle(.plain).foregroundStyle(manusBlue) }
            }.padding(18).frame(width: 360, height: 300).background(meowCanvas).preferredColorScheme(.dark)
        }
        .onChange(of: detailsOpen) { _, value in actions.holdOpen(value) }
        .onDisappear { actions.holdOpen(false) }
    }
}
