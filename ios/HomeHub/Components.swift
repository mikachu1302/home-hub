import SwiftUI
import UIKit
import HomeHubCore

/// Sizes that are the same in both styles (Android's `Dimens`).
enum Dimens {
    static let screenPadding: CGFloat = 16
    static let topPadding: CGFloat = 8
    static let gap: CGFloat = 12
    static let rowPadding: CGFloat = 16
    static let iconBox: CGFloat = 44
    static let buttonHeight: CGFloat = 48
    static let menuEntryHeight: CGFloat = 88
}

private struct HapticsKey: EnvironmentKey { static let defaultValue = true }
private struct BackKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }

extension EnvironmentValues {
    /// "Haptic feedback" (Settings > Remote): a light vibration when a key is pressed, on every page.
    var haptics: Bool {
        get { self[HapticsKey.self] }
        set { self[HapticsKey.self] = newValue }
    }

    /// Back to the menu, for the header's small back key; nil on the menu itself.
    var backAction: (() -> Void)? {
        get { self[BackKey.self] }
        set { self[BackKey.self] = newValue }
    }
}

/// What one touch on a key is doing.
private final class KeyTouch {
    var downFired = false
    var finished = false
    var window: Task<Void, Never>?
    var ticker: Task<Void, Never>?
}

/// One key, drawn for the current style: tv-remote's key without its TV connection (Android's ui/Controls.kt
/// `RemoteButton`). `onPress` fires on touch down so it feels immediate; with `repeats`, holding the key calls it again
/// every `repeatEvery` after 400 ms, with `true` for the repeats. `onClick` fires on release, for keys that open or
/// toggle something. `active` marks a state that is on; `strong` keeps the glowing border; `ghost` draws no
/// background or border. `content` gets the colour to draw in. VoiceOver's double tap is one press.
struct KeyButton<Content: View>: View {
    @Environment(\.term) private var term
    @Environment(\.swipeable) private var swipeable
    @Environment(\.haptics) private var haptics
    @Environment(\.isEnabled) private var enabled

    let description: String
    var width: CGFloat?
    var height: CGFloat?
    var repeats = false
    var repeatEvery: UInt64 = 150
    var look: Look = .normal
    var active = false
    var activeColor: Color?
    /// A decorative colour for the label (the flag colours on the HDMI keys); state colours still win.
    var tint: Color?
    var strong = false
    var ghost = false
    var shape: KeyShape?
    var identifier: String?
    var onPress: ((Bool) -> Void)?
    var onClick: (() -> Void)?
    @ViewBuilder var content: (Color) -> Content

    @State private var pressed = false
    @State private var touch: KeyTouch?
    @State private var ignore = false
    @GestureState private var isDown = false

    private var keyShape: KeyShape { shape ?? term.controlShape }
    private var accent: Color { look == .action ? term.action : term.primary }
    private var glowColor: Color? { !enabled ? nil : active ? (activeColor ?? accent) : strong ? accent : nil }

    private var contentColor: Color {
        if !enabled { return term.dim.opacity(0.45) }
        if active { return activeColor ?? accent }
        if let tint { return tint }
        switch look {
        case .primary: return term.primary
        case .action: return term.action
        case .normal: return term.crt ? term.text : term.dim
        }
    }

    private var fill: Color {
        if ghost { return .clear }
        if pressed { return accent.opacity(0.30).overBackground(term.surface) }
        if strong && !term.crt { return term.bg }
        return term.surface
    }

    var body: some View {
        ZStack { content(contentColor) }
            .frame(minWidth: width, maxWidth: width ?? .infinity, minHeight: height, maxHeight: height ?? .infinity)
            .background(keyShape.fill(fill))
            .overlay(border)
            .background(glow)
            .contentShape(keyShape)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, state, _ in state = true }
                    .onChanged { value in
                        guard enabled else { return }
                        if value.translation == .zero { ignore = false }
                        if ignore { return }
                        if touch == nil { begin() }
                        if let t = touch, !t.downFired, swipeable, hypot(value.translation.width, value.translation.height) > 10 {
                            ignore = true
                            end(completed: false)
                        }
                        // A finger that slides off the key does not click it on release.
                        if hypot(value.translation.width, value.translation.height) > 40 && onPress == nil { ignore = true; end(completed: false) }
                    }
                    .onEnded { _ in if !ignore { end(completed: true) } }
            )
            .onChange(of: isDown) { down in
                if down { return }
                ignore = false
                DispatchQueue.main.async { if touch != nil { end(completed: false) } }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier ?? "key-" + description)
            .accessibilityAction(.default) {
                guard enabled else { return }
                onPress?(false)
                onClick?()
            }
    }

    @ViewBuilder private var border: some View {
        if ghost {
            EmptyView()
        } else if let g = glowColor {
            keyShape.strokeBorder(g, lineWidth: 2)
        } else {
            keyShape.strokeBorder(enabled ? term.paneBorder : term.border.opacity(0.5), lineWidth: term.borderWidth)
        }
    }

    @ViewBuilder private var glow: some View {
        if let g = glowColor, !ghost {
            ZStack {
                keyShape.stroke(g.opacity(0.05), lineWidth: 18)
                keyShape.stroke(g.opacity(0.08), lineWidth: 12)
                keyShape.stroke(g.opacity(0.16), lineWidth: 7)
            }
        }
    }

    private func begin() {
        let t = KeyTouch()
        touch = t
        pressed = true
        if swipeable {
            // The touch may be a swipe (next section): wait briefly; a quick tap still goes out as one press.
            t.window = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled || t.finished { return }
                fireDown(t)
            }
        } else {
            fireDown(t)
        }
    }

    private func fireDown(_ t: KeyTouch) {
        t.downFired = true
        guard let onPress else { return }
        if haptics { Haptics.tap() }
        onPress(false)
        if repeats {
            t.ticker = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                while !Task.isCancelled {
                    onPress(true)
                    try? await Task.sleep(nanoseconds: repeatEvery * 1_000_000)
                }
            }
        }
    }

    private func end(completed: Bool) {
        guard let t = touch, !t.finished else { return }
        t.finished = true
        t.window?.cancel()
        t.ticker?.cancel()
        if completed {
            if !t.downFired {
                if haptics { Haptics.tap() }
                onPress?(false)
            } else if onPress == nil && haptics {
                Haptics.tap()
            }
            onClick?()
        }
        touch = nil
        pressed = false
    }
}

// MARK: - text helpers

extension View {
    /// The CRT text glow when `on`.
    func glowIf(_ on: Bool, _ color: Color) -> some View { shadow(color: on ? color.opacity(0.75) : .clear, radius: 5) }
}

/// Text in the style's font.
struct TText: View {
    @Environment(\.term) private var term
    let text: String
    var size: CGFloat = 15
    var bold = false
    var color: Color?

    init(_ text: String, size: CGFloat = 15, bold: Bool = false, color: Color? = nil) {
        self.text = text; self.size = size; self.bold = bold; self.color = color
    }

    var body: some View {
        Text(text).font(term.font(size, bold: bold)).foregroundColor(color ?? term.text)
    }
}

// MARK: - the page header

/// The small back key at the start of a page header: smaller than the other header keys, the same on every page.
struct BackKeyView: View {
    @Environment(\.term) private var term
    let onBack: () -> Void

    var body: some View {
        KeyButton(description: "Back to the menu", width: term.crt ? 40 : 38, height: term.crt ? 40 : 38,
                  shape: term.crt ? nil : .round, identifier: "back", onClick: onBack) {
            Glyph(name: "arrow-left", color: $0, size: 18, strokeWidth: 2.4)
        }
    }
}

/// Size of the keys in the header: tv-remote's 52 pt squares (CRT) and 46 pt circles (glass).
func headerKeySize(_ term: TermTheme) -> CGFloat { term.crt ? 52 : 46 }

/// The top of every page, drawn like tv-remote's header (docs/DESIGN.md): glass is one rounded pane with a key on
/// either side, the title and a status chip under it; CRT is a plain row with square keys, the title as "> NAME" in the
/// alive colour and an upper-case status line.
struct PageHeader<Leading: View, Trailing: View>: View {
    @Environment(\.term) private var term
    @Environment(\.backAction) private var back
    let title: String
    var status: String?
    var statusColor: Color?
    var hasLeading: Bool
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, status: String? = nil, statusColor: Color? = nil,
         @ViewBuilder trailing: @escaping () -> Trailing) where Leading == EmptyView {
        self.title = title; self.status = status; self.statusColor = statusColor; self.hasLeading = false
        self.leading = { EmptyView() }; self.trailing = trailing
    }

    init(_ title: String, status: String? = nil, statusColor: Color? = nil,
         @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title; self.status = status; self.statusColor = statusColor; self.hasLeading = true
        self.leading = leading; self.trailing = trailing
    }

    var body: some View {
        let color = statusColor ?? term.dim
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                if hasLeading { leading() } else if let back { BackKeyView(onBack: back) }
                VStack(alignment: .leading, spacing: 0) {
                    if term.crt {
                        Text("> " + title.uppercased()).font(term.font(18)).foregroundColor(term.primary).glowIf(true, term.primary)
                            .lineLimit(1).accessibilityAddTraits(.isHeader)
                        if let status {
                            Text(status.uppercased()).font(term.font(14)).foregroundColor(color).lineLimit(1)
                        }
                    } else {
                        Text(title).font(term.font(17, bold: true)).foregroundColor(term.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                        if let status { StatusChip(text: status, color: color).padding(.top, 6) }
                    }
                }
                .padding(.leading, !hasLeading && back == nil && !term.crt ? 4 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
            }
            .frame(minHeight: term.crt ? headerKeySize(term) : nil)
            .padding(term.crt ? 0 : 12)
            .background(term.crt ? nil : KeyShape(radius: 20).fill(term.surface))
            .overlay(term.crt ? nil : KeyShape(radius: 20).strokeBorder(term.paneBorder, lineWidth: term.borderWidth))
            FlagLine()
        }
    }
}

extension PageHeader where Trailing == EmptyView, Leading == EmptyView {
    init(_ title: String, status: String? = nil, statusColor: Color? = nil) {
        self.init(title, status: status, statusColor: statusColor, trailing: { EmptyView() })
    }
}

/// Pride and other flag palettes: a thin rainbow line under the header (Home Hub addition).
struct FlagLine: View {
    @Environment(\.term) private var term
    var body: some View {
        if let stripes = term.palette.stripes {
            RoundedRectangle(cornerRadius: 2)
                .fill(LinearGradient(colors: stripes.map { Color(hex: $0) }, startPoint: .leading, endPoint: .trailing))
                .frame(height: 3)
                .accessibilityHidden(true)
        }
    }
}

/// tv-remote's status chip: a coloured dot and text in a faint pill of the same colour.
struct StatusChip: View {
    @Environment(\.term) private var term
    let text: String
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(term.font(12)).foregroundColor(color).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.12)))
        .overlay(Capsule().strokeBorder(color.opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}

/// A header key: tv-remote's square text key (CRT) or round icon key (glass).
struct HeaderKey: View {
    @Environment(\.term) private var term
    let description: String
    let crtText: String
    let glyph: String
    var onPress: (() -> Void)?
    var onClick: (() -> Void)?

    var body: some View {
        let size = headerKeySize(term)
        KeyButton(description: description, width: size, height: size, shape: term.crt ? nil : .round,
                  onPress: onPress.map { f in { _ in f() } }, onClick: onClick) { color in
            if term.crt { Text(crtText).font(term.font(13)).foregroundColor(color).lineLimit(1) } else { Glyph(name: glyph, color: color, size: 22) }
        }
    }
}

/// A text key for the header (for example "Edit"), as high as the other header keys.
struct HeaderTextKey: View {
    @Environment(\.term) private var term
    let description: String
    let text: String
    let onClick: () -> Void

    var body: some View {
        KeyButton(description: description, height: headerKeySize(term), shape: term.crt ? nil : .round, onClick: onClick) { color in
            Text(term.crt ? text.uppercased() : text).font(term.font(13, bold: !term.crt)).foregroundColor(color).lineLimit(1)
                .padding(.horizontal, 14)
        }
        .fixedSize()
    }
}

// MARK: - lists and dialogs

/// A list with drag handles: hold the handle and drag past the neighbours to move a row. VoiceOver gets "Move up" /
/// "Move down" on every row instead. `onMove` gets the index and the step.
struct ReorderableList<Item, Row: View>: View {
    @Environment(\.term) private var term
    let items: [Item]
    let keyOf: (Item) -> String
    let nameOf: (Item) -> String
    let onMove: (Int, Int) -> Void
    @ViewBuilder let row: (Item) -> Row

    @State private var dragging: String?
    @State private var offset: CGFloat = 0
    private let rowHeight: CGFloat = 60

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items.enumerated().map { KeyedRow(id: keyOf($0.element), index: $0.offset, item: $0.element) }) { r in
                let k = r.id, index = r.index, item = r.item
                HStack(spacing: 8) {
                    Glyph(name: "grip", color: term.dim, size: 22)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .global)
                                .onChanged { value in
                                    if dragging != k { dragging = k; offset = 0; lastTranslation = 0 }
                                    offset += value.translation.height - lastTranslation
                                    lastTranslation = value.translation.height
                                    guard let at = items.firstIndex(where: { keyOf($0) == k }) else { return }
                                    if offset > rowHeight / 2 && at < items.count - 1 {
                                        onMove(at, 1); offset -= rowHeight
                                    } else if offset < -rowHeight / 2 && at > 0 {
                                        onMove(at, -1); offset += rowHeight
                                    }
                                }
                                .onEnded { _ in dragging = nil; offset = 0; lastTranslation = 0 }
                        )
                        .accessibilityLabel("Reorder \(nameOf(item))")
                    row(item)
                }
                .frame(height: rowHeight)
                .background(dragging == k ? term.buttonShape.fill(term.surface) : nil)
                .overlay(dragging == k ? term.buttonShape.strokeBorder(term.primary, lineWidth: 1) : nil)
                .offset(y: dragging == k ? offset : 0)
                .zIndex(dragging == k ? 1 : 0)
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: "Move up") { onMove(index, -1) }
                .accessibilityAction(named: "Move down") { onMove(index, 1) }
            }
        }
    }

    @State private var lastTranslation: CGFloat = 0
}

/// A row of a `ReorderableList`, identified by its key so a dragged row keeps its gesture while the list reorders.
private struct KeyedRow<T>: Identifiable {
    let id: String
    let index: Int
    let item: T
}

/// A themed sheet with a title, content and buttons at the bottom (Android's AlertDialog).
struct Dialog<Content: View, Buttons: View>: View {
    @Environment(\.term) private var term
    let title: String
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(term.font(19, bold: true)).foregroundColor(term.text).accessibilityAddTraits(.isHeader)
                content()
                HStack(spacing: 4) {
                    Spacer()
                    buttons()
                }
            }
            .padding(20)
            .background(term.controlShape.fill(term.surface))
            .overlay(term.controlShape.strokeBorder(term.paneBorder, lineWidth: term.borderWidth))
            .padding(24)
        }
    }
}

/// A text field in the style (Android's OutlinedTextField with a label).
struct TField: View {
    @Environment(\.term) private var term
    let label: String
    @Binding var text: String
    var secure = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(term.font(12)).foregroundColor(term.dim)
            Group {
                if secure { SecureField("", text: $text) } else { TextField("", text: $text) }
            }
            .font(term.font(16))
            .foregroundColor(term.text)
            .keyboardType(keyboard)
            .textInputAutocapitalization(keyboard == .default ? .sentences : .never)
            .autocorrectionDisabled(keyboard != .default)
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(term.buttonShape.fill(term.bg))
            .overlay(term.buttonShape.strokeBorder(term.border, lineWidth: 1))
            .accessibilityLabel(label)
        }
    }
}

/// Rename a menu entry: a blank name or "Default" goes back to the default title.
struct RenameDialog: View {
    @Environment(\.term) private var term
    let current: String
    let defaultName: String
    let onSave: (String) -> Void
    let onDismiss: () -> Void
    @State private var name = ""

    var body: some View {
        Dialog(title: "Rename") {
            TField(label: "Name", text: $name)
        } buttons: {
            TButton(kind: .text, action: { onSave("") }) { Text("Default (\(defaultName))") }
            TButton(kind: .text, action: onDismiss) { Text("Cancel") }
            TButton(kind: .text, action: { onSave(name) }) { Text("Save") }
        }
        .onAppear { name = current }
    }
}

/// A short message at the bottom (Android's snackbar), shown for a few seconds.
struct Toast: View {
    @Environment(\.term) private var term
    let text: String

    var body: some View {
        Text(text).font(term.font(14)).foregroundColor(term.text)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(term.buttonShape.fill(term.surface))
            .overlay(term.buttonShape.strokeBorder(term.primary.opacity(0.5), lineWidth: 1))
            .padding(.horizontal, 16).padding(.bottom, 12)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

/// An on/off switch in the style.
struct TToggle: View {
    @Environment(\.term) private var term
    let title: String
    var subtitle: String?
    @Binding var on: Bool

    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(term.font(16)).foregroundColor(term.text)
                if let subtitle { Text(subtitle).font(term.font(12)).foregroundColor(term.dim) }
            }
        }
        .tint(term.primary)
        .frame(minHeight: 48)
    }
}

/// A row of choices, one selected (Android's segmented buttons / radio chips).
struct Choice<T: Hashable>: View {
    @Environment(\.term) private var term
    let options: [(T, String)]
    let selected: T
    let onSelect: (T) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.0) { value, label in
                let on = value == selected
                Button { onSelect(value) } label: {
                    Text(label).font(term.font(14, bold: on)).foregroundColor(on ? term.bg : term.text)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(term.buttonShape.fill(on ? term.primary : Color.clear))
                        .overlay(term.buttonShape.strokeBorder(on ? term.primary : term.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// The output icons, drawn from path data (generated from Android's ui/Icons.kt).
struct OutputIconView: View {
    let icon: OutputIcon
    var color: Color
    var size: CGFloat = 24

    var body: some View {
        SVGShape(d: GlyphData.outputs[icon.id] ?? "")
            .stroke(color, style: StrokeStyle(lineWidth: 2 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
