import SwiftUI
import WidgetKit

private struct ShortcutEntry: TimelineEntry {
    let date: Date
}

private struct ShortcutProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShortcutEntry { ShortcutEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (ShortcutEntry) -> Void) {
        completion(ShortcutEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShortcutEntry>) -> Void) {
        completion(Timeline(entries: [ShortcutEntry(date: .now)], policy: .never))
    }
}

private enum Shortcut: String {
    case chat, dictate, voice
    var title: String {
        switch self {
        case .chat: return "星语对话"
        case .dictate: return "星语听写"
        case .voice: return "星语语音"
        }
    }
    var symbol: String {
        switch self {
        case .chat: return "bubble.left.and.bubble.right.fill"
        case .dictate: return "mic.fill"
        case .voice: return "waveform"
        }
    }
    var subtitle: String {
        switch self {
        case .chat: return "打开星语"
        case .dictate: return "说话转文字"
        case .voice: return "进入连续语音对话"
        }
    }
    var destination: URL { URL(string: "wristai://\(rawValue)")! }
}

private struct WidgetOrbit: View {
    let shortcut: Shortcut
    var body: some View {
        ZStack {
            Circle().strokeBorder(lineWidth: 1).opacity(0.55)
            Circle().strokeBorder(lineWidth: 1.5).padding(4)
            Image(systemName: shortcut.symbol).font(.system(size: 14, weight: .medium))
        }.widgetAccentable().accessibilityHidden(true)
    }
}

private struct ShortcutView: View {
    @Environment(\.widgetFamily) var family
    let shortcut: Shortcut

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                Label(shortcut.title, systemImage: shortcut.symbol)
            case .accessoryRectangular:
                HStack(spacing: 6) {
                    WidgetOrbit(shortcut: shortcut).frame(width: 29,height: 29)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shortcut.title).font(.headline)
                        Text(shortcut.subtitle).font(.caption2)
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }
            case .accessoryCorner:
                WidgetOrbit(shortcut: shortcut).frame(width: 34,height: 34)
                    .widgetLabel { Text(shortcut.title) }
            default:
                ZStack {
                    AccessoryWidgetBackground()
                    WidgetOrbit(shortcut: shortcut).padding(5)
                }
            }
        }
        .widgetURL(shortcut.destination)
        .containerBackground(.clear, for: .widget)
        .accessibilityLabel(shortcut.title)
    }
}

private protocol ShortcutMode {
    static var shortcut: Shortcut { get }
}
private enum ChatMode: ShortcutMode {
    static let shortcut = Shortcut.chat
}
private enum DictateMode: ShortcutMode {
    static let shortcut = Shortcut.dictate
}
private enum VoiceMode: ShortcutMode {
    static let shortcut = Shortcut.voice
}

private struct ShortcutWidget<Mode: ShortcutMode>: Widget {
    init() {}
    private var shortcut: Shortcut { Mode.shortcut }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "WristAI.\(shortcut.rawValue)", provider: ShortcutProvider()) { _ in
            ShortcutView(shortcut: shortcut)
        }
        .configurationDisplayName(shortcut.title)
        .description(shortcut.subtitle)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

@main
struct WristAIWidgets: WidgetBundle {
    var body: some Widget {
        ShortcutWidget<ChatMode>()
        ShortcutWidget<DictateMode>()
        ShortcutWidget<VoiceMode>()
    }
}
