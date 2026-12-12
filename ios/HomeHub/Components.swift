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
    static let menuEntryHeight: CGFloat = 72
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

/// Android's BackHandler: while `enabled`, back (the header's key, the edge swipe, VoiceOver's escape) runs `action`
/// instead of going to the menu; the innermost one wins (`HomeModel.goBack`).
private struct BackHandler: ViewModifier {
    @EnvironmentObject private var vm: HomeModel
    let enabled: Bool
    let action: () -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { update(enabled) }
            .onChange(of: enabled) { update($0) }
            .onDisappear { vm.removeBackHandler(id) }
    }

    private func update(_ on: Bool) {
        if on { vm.setBackHandler(id, action) } else { vm.removeBackHandler(id) }
    }
}

extension View {
    func backHandler(enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        modifier(BackHandler(enabled: enabled, action: action))
    }
}

/// What one touch on a key is doing.
private final class KeyTouch {
    var downFired = false
    var finished = false
    var window: Task<Void, Never>?
    var ticker: Task<Void, Never>?
}

/// How far a finger may move on a key that acts on release before the touch counts as a scroll or swipe, not a tap.
private let tapSlop: CGFloat = 10

/// One key, drawn for the current style, with tv-remote's touch rules (Android's ui/Controls.kt `RemoteButton`; the TV
/// remote's `RemoteButton` builds on it). `onPress` fires on touch down so it feels immediate; with `repeats`, holding
/// the key calls it again every `repeatEvery` ms after 400 ms, with `true` for the repeats. `onRelease` follows every
/// press that went down, also when the touch is taken over (never leave a key held). On a swipeable page a touch waits
/// 100 ms to see whether it becomes a swipe; a quick tap inside that window runs `onTap` (else press and release at
/// once). `onClick` fires on release, for keys that open or toggle something; moving the finger cancels it, so a scroll
/// that starts on such a key does nothing. `active` marks a state that is on; `strong` keeps the glowing border;
/// `ghost` draws no background or border. `content` gets the colour to draw in. VoiceOver's double tap is one press.
struct KeyButton<Content: View>: View {
    @Environment(\.term) private var term
    @Environment(\.swipeable) private var swipeable
    @Environment(\.haptics) private var haptics
    @Environment(\.isEnabled) private var enabled
    @EnvironmentObject private var pageDrag: PageDragState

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
    var onRelease: (() -> Void)?
    var onTap: (() -> Void)?
    var onClick: (() -> Void)?
    @ViewBuilder var content: (Color) -> Content

    @State private var pressed = false
    @State private var touch: KeyTouch?
    /// The current touch moved like a swipe or scroll: ignore the rest of it. Cleared when the finger lifts and at the
    /// first event of the next touch (which starts with zero movement), so a missed lift cannot swallow a tap.
    @State private var ignore = false
    @GestureState private var isDown = false

    private var keyShape: KeyShape { shape ?? term.controlShape }
    private var accent: Color { look == .action ? term.action : term.primary }
    private var glowColor: Color? { !enabled ? nil : active ? (activeColor ?? accent) : strong ? accent : nil }
    private var actsOnDown: Bool { onPress != nil || onTap != nil }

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
            .background(glowLayer)
            .contentShape(keyShape)
            // Simultaneous, so a scroll view or pager around the key still scrolls; global, so a scroll counts as movement.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .updating($isDown) { _, state, _ in state = true }
                    .onChanged { value in
                        guard enabled else { return }
                        if value.translation == .zero { ignore = false }
                        if ignore { return }
                        if touch == nil { begin() }
                        let moved = hypot(value.translation.width, value.translation.height)
                        // A touch that travels before the key went down is a swipe, not a press; one on a key that acts
                        // on release is a scroll, not a click.
                        if let t = touch, moved > tapSlop, (!t.downFired && swipeable) || !actsOnDown {
                            ignore = true
                            end(completed: false)
                        }
                    }
                    .onEnded { _ in if !ignore { end(completed: true) } }
            )
            .onChange(of: isDown) { down in
                if down { return }
                ignore = false
                // Without an `onEnded` the touch was taken over (a swipe, the system): release without clicking.
                DispatchQueue.main.async { if touch != nil { end(completed: false) } }
            }
            .onChange(of: pageDrag.dragging) { dragging in
                if dragging, let t = touch, !t.downFired {
                    ignore = true
                    end(completed: false)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(description)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier(identifier ?? "key-" + description)
            .accessibilityAction(.default) {
                guard enabled else { return }
                tap()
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

    @ViewBuilder private var glowLayer: some View {
        if let g = glowColor, !ghost { Color.clear.glow(g, keyShape) }
    }

    private func begin() {
        let t = KeyTouch()
        touch = t
        pressed = true
        if swipeable && actsOnDown {
            // The touch may be a swipe (next page, or the system's home gesture): wait briefly. If the pager or the
            // system takes the touch over, nothing is sent; a quick tap is sent as one press.
            t.window = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 100_000_000)
                if Task.isCancelled || t.finished { return }
                fireDown(t)
            }
        } else if actsOnDown {
            fireDown(t)
        }
    }

    private func fireDown(_ t: KeyTouch) {
        t.downFired = true
        if haptics { Haptics.tap() }
        onPress?(false)
        if repeats, let onPress {
            t.ticker = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                while !Task.isCancelled {
                    onPress(true)
                    try? await Task.sleep(nanoseconds: repeatEvery * 1_000_000)
                }
            }
        }
    }

    /// A whole press at once: a quick tap inside the swipe window, or VoiceOver's double tap.
    private func tap() {
        if let onTap {
            onTap()
        } else if onPress != nil {
            onPress?(false)
            onRelease?()
        }
    }

    private func end(completed: Bool) {
        guard let t = touch, !t.finished else { return }
        t.finished = true
        t.window?.cancel()
        t.ticker?.cancel()
        if t.downFired {
            onRelease?()
        } else if completed && actsOnDown {
            if haptics { Haptics.tap() }
            tap()
        } else if completed && haptics {
            Haptics.tap()
        }
        if completed { onClick?() }
        touch = nil
        pressed = false
    }
}

// MARK: - text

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
                  shape: term.square ? nil : .round, identifier: "back", onClick: onBack) {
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
                        Text("> " + title.uppercased()).font(term.font(18)).foregroundColor(term.primary).textGlow(term.primary)
                            .lineLimit(1).accessibilityAddTraits(.isHeader)
                        if let status, !status.isEmpty {
                            Text(status.uppercased()).font(term.font(14)).foregroundColor(color).lineLimit(1)
                        }
                    } else {
                        Text(title).font(term.font(17, bold: true)).foregroundColor(term.text).lineLimit(1).accessibilityAddTraits(.isHeader)
                        if let status, !status.isEmpty { StatusChip(text: status, color: color).padding(.top, 6) }
                    }
                }
                .padding(.leading, !hasLeading && back == nil && !term.crt ? 4 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing()
            }
            .frame(minHeight: term.crt ? headerKeySize(term) : nil)
            .padding(term.crt ? 0 : 12)
            .background(term.crt ? nil : term.cornered(KeyShape(radius: 20)).fill(term.surface))
            .overlay(term.crt ? nil : term.cornered(KeyShape(radius: 20)).strokeBorder(term.paneBorder, lineWidth: term.borderWidth))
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
    var dot = true

    var body: some View {
        HStack(spacing: 5) {
            if dot { Circle().fill(color).frame(width: 6, height: 6) }
            Text(text).font(term.font(12)).foregroundColor(color).lineLimit(1)
        }
        .padding(.horizontal, 9).padding(.vertical, 2)
        .background(term.cornered(.round).fill(color.opacity(0.12)))
        .overlay(term.cornered(.round).strokeBorder(color.opacity(0.5), lineWidth: 1))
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
        KeyButton(description: description, width: size, height: size, shape: term.square ? nil : .round,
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
        KeyButton(description: description, height: headerKeySize(term), shape: term.square ? nil : .round, onClick: onClick) { color in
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
                        .accessibilityAction(named: "Move up") { onMove(index, -1) }
                        .accessibilityAction(named: "Move down") { onMove(index, 1) }
                    row(item)
                }
                .frame(height: rowHeight)
                .background(dragging == k ? term.buttonShape.fill(term.surface) : nil)
                .overlay(dragging == k ? term.buttonShape.strokeBorder(term.primary, lineWidth: 1) : nil)
                .offset(y: dragging == k ? offset : 0)
                .zIndex(dragging == k ? 1 : 0)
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
/// A themed dialog over the whole screen (Android's AlertDialog): a tap beside it or VoiceOver's escape gesture runs
/// `onDismiss`, and VoiceOver stays inside it while it is open.
struct Dialog<Content: View, Buttons: View>: View {
    @Environment(\.term) private var term
    let title: String
    let onDismiss: () -> Void
    @ViewBuilder var content: () -> Content
    @ViewBuilder var buttons: () -> Buttons

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea().onTapGesture(perform: onDismiss).accessibilityHidden(true)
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
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, onDismiss)
            .padding(24)
        }
    }
}

/// Asks before a custom page goes (from the menu's Edit and from the page's own editor).
struct DeletePageDialog: View {
    @Environment(\.term) private var term
    let title: String
    let onDelete: () -> Void
    let onCancel: () -> Void

    var body: some View {
        Dialog(title: "Delete \"\(title)\"?", onDismiss: onCancel) {
            TText("Devices are not affected.", color: term.dim)
        } buttons: {
            TButton(kind: .text, action: onCancel) { Text("Cancel") }
            TButton(kind: .text, action: onDelete) { Text("Delete").foregroundColor(term.warn) }
        }
    }
}

/// A text field in the style (Android's OutlinedTextField with a label).
/// A text field in the style (Android's OutlinedTextField with a label). `error` marks the text as invalid, in words.
struct TField: View {
    @Environment(\.term) private var term
    let label: String
    @Binding var text: String
    var placeholder = ""
    var secure = false
    var keyboard: UIKeyboardType = .default
    var capitalization: TextInputAutocapitalization?
    var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(term.font(12)).foregroundColor(term.dim)
            Group {
                if secure { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
            }
            .font(term.font(16))
            .foregroundColor(term.text)
            .tint(term.primary)
            .keyboardType(keyboard)
            .textInputAutocapitalization(capitalization ?? (keyboard == .default ? .sentences : .never))
            .autocorrectionDisabled(keyboard != .default || capitalization != nil)
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(term.buttonShape.fill(term.bg))
            .overlay(term.buttonShape.strokeBorder(error == nil ? term.border : term.warn, lineWidth: 1))
            .accessibilityLabel(label)
            if let error { Text(error).font(term.font(12)).foregroundColor(term.warn) }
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
        Dialog(title: "Rename", onDismiss: onDismiss) {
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

// MARK: - swiping between pages (the remote's pad pages, a custom page's sections)

/// Pages side by side; a sideways swipe moves to the next one (resisting at the ends). While a swipe runs, keys on the
/// pages hear it (`PageDragState`) and send nothing. `page` is the one shown.
struct SwipePager<Page: View>: View {
    @EnvironmentObject private var drag: PageDragState
    let count: Int
    @Binding var page: Int
    var spacing: CGFloat = 0
    @ViewBuilder let content: (Int) -> Page
    @State private var dragX: CGFloat = 0
    @State private var swiping = false

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let shown = min(max(page, 0), count - 1)
            HStack(spacing: spacing) {
                ForEach(0..<count, id: \.self) { i in
                    content(i).frame(width: width, height: proxy.size.height).accessibilityHidden(i != shown)
                }
            }
            .environment(\.swipeable, true)
            .offset(x: -CGFloat(shown) * (width + spacing) + dragX)
            .frame(width: width, height: proxy.size.height, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if !swiping {
                            guard abs(value.translation.width) > abs(value.translation.height) else { return }
                            swiping = true
                            drag.dragging = true
                        }
                        var x = value.translation.width
                        if (shown == 0 && x > 0) || (shown == count - 1 && x < 0) { x /= 3 } // pull harder at the ends
                        dragX = x
                    }
                    .onEnded { value in
                        defer {
                            swiping = false
                            drag.dragging = false
                        }
                        guard swiping else { return }
                        var target = shown
                        if value.translation.width < -width * 0.2 || value.predictedEndTranslation.width < -width * 0.5 { target += 1 }
                        if value.translation.width > width * 0.2 || value.predictedEndTranslation.width > width * 0.5 { target -= 1 }
                        withAnimation(.easeOut(duration: 0.22)) {
                            page = min(max(target, 0), count - 1)
                            dragX = 0
                        }
                    }
            )
        }
    }
}

/// tv-remote's pager dots: one per page, the current one a longer bar. Tapping a dot goes to that page. With
/// `flagColours`, a flag palette colours the other dots; the TV page keeps them plain.
struct PagerDots: View {
    @Environment(\.term) private var term
    let count: Int
    @Binding var page: Int
    var flagColours = true
    /// What VoiceOver calls page `i` ("Numbers", "Section 2").
    let label: (Int) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let selected = i == page
                Button {
                    withAnimation(.easeOut(duration: 0.22)) { page = i }
                } label: {
                    (term.square ? AnyShape(Rectangle()) : AnyShape(Capsule()))
                        .fill(selected ? term.primary : flagColours && term.palette.stripes != nil ? term.accent(i) : term.border)
                        .frame(width: selected ? 22 : 8, height: 8)
                        .frame(width: 36, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label(i)), page \(i + 1) of \(count)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("dot-\(i)")
            }
        }
        .frame(height: 24)
        .animation(.easeOut(duration: 0.2), value: page)
    }
}

// MARK: - the shapes of the remote's controls (shared by the TV remote and the IR pages)

/// The arrows of a D-pad; the raw value is the glyph's name.
enum PadDirection: String, CaseIterable { case up, down, left, right }

/// The four arrows and OK as a cross of square keys (CRT) or inside a round dial (glass), as big as the space allows.
/// `arrow` and `ok` draw the keys at the size they get: tv-remote's TV keys or IR keys.
struct DirectionPad<Arrow: View, Ok: View>: View {
    @Environment(\.term) private var term
    @ViewBuilder let arrow: (PadDirection, CGFloat) -> Arrow
    @ViewBuilder let ok: (CGFloat) -> Ok

    var body: some View {
        GeometryReader { proxy in
            if term.crt {
                let cell = max(40, min(92, (proxy.size.height - 12) / 3, (proxy.size.width - 12) / 3))
                VStack(spacing: 6) {
                    arrow(.up, cell)
                    HStack(spacing: 6) { arrow(.left, cell); ok(cell); arrow(.right, cell) }
                    arrow(.down, cell)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                // 272 pt when there is room (the glow around the ring needs a little air), smaller otherwise.
                let dial = max(120, min(272, proxy.size.height - 16, proxy.size.width - 16))
                let s = dial / 272
                ZStack {
                    DialFace(size: dial)
                    arrow(.up, 64 * s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 10 * s)
                    arrow(.down, 64 * s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10 * s)
                    arrow(.left, 64 * s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 10 * s)
                    arrow(.right, 64 * s).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).padding(.trailing, 10 * s)
                    ok(100 * s)
                }
                .frame(width: dial, height: dial)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
    }
}

/// The glass dial's face: soft glow, the ring fading between the two accents (or through a flag's colours), a dark face.
private struct DialFace: View {
    @Environment(\.term) private var term
    let size: CGFloat

    var body: some View {
        let stripes = term.palette.stripes ?? []
        let colours: [UInt32] = stripes.count >= 2 ? stripes + [stripes[0]] : [term.palette.primary, term.palette.action, term.palette.primary]
        ZStack {
            Circle().stroke(term.action.opacity(0.10), lineWidth: 16).padding(-2)
            Circle().stroke(term.primary.opacity(0.10), lineWidth: 8).padding(2)
            Circle().fill(RadialGradient(colors: [term.surface, term.bg], center: .center, startRadius: 0, endRadius: size / 2)).padding(2)
            Circle().strokeBorder(AngularGradient(colors: colours.map { Color(hex: $0) }, center: .center), lineWidth: 4).padding(2)
        }
        .accessibilityHidden(true)
    }
}

/// The last row of a remote's bottom cluster: a one-column key on the left (the switch to the other TV page), a
/// two-column key on the right, 6 pt apart, the same height.
struct OneTwoRow<Left: View, Right: View>: View {
    var height: CGFloat = 56
    @ViewBuilder let left: (_ width: CGFloat) -> Left
    @ViewBuilder let right: (_ width: CGFloat) -> Right

    var body: some View {
        GeometryReader { proxy in
            let one = max(0, (proxy.size.width - 6) / 3)
            HStack(spacing: 6) {
                left(one)
                right(max(0, proxy.size.width - 6 - one))
            }
        }
        .frame(height: height)
    }
}

/// The key that switches straight between the Android TV page and the TV page: acts on release, plain look.
struct PageSwitchKey: View {
    @Environment(\.term) private var term
    let text: String
    let description: String
    let identifier: String
    let width: CGFloat
    let onClick: () -> Void

    var body: some View {
        KeyButton(description: description, width: width, height: term.key(56), shape: term.square ? nil : KeyShape(radius: 28), identifier: identifier, onClick: onClick) { color in
            Text(text).font(term.font(term.crt ? 13 : 15, bold: !term.crt)).foregroundColor(color).lineLimit(1)
        }
    }
}

/// tv-remote's rocker: a key on top, a label, a key below; square keys in a column (CRT) or round keys in one tall
/// pane (glass). `key` draws the keys at the height and shape they get.
struct RockerFrame<Key: View>: View {
    @Environment(\.term) private var term
    let title: String
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let key: (_ top: Bool, _ height: CGFloat, _ shape: KeyShape?) -> Key

    var body: some View {
        let keyHeight = (height - 40) / 2
        VStack(spacing: 0) {
            key(true, term.crt ? keyHeight : keyHeight - 8, term.crt ? nil : term.cornered(KeyShape(radius: width / 2)))
            Spacer(minLength: 0)
            Text(term.crt ? title.uppercased() : title).font(term.font(term.crt ? 14 : 12)).foregroundColor(term.dim).lineLimit(1)
            Spacer(minLength: 0)
            key(false, term.crt ? keyHeight : keyHeight - 8, term.crt ? nil : term.cornered(KeyShape(radius: width / 2)))
        }
        .padding(term.crt ? 0 : 8)
        .frame(width: width, height: height)
        .background(term.crt ? nil : term.cornered(KeyShape(radius: width / 2)).fill(term.surface))
        .overlay(term.crt ? nil : term.cornered(KeyShape(radius: width / 2)).strokeBorder(term.paneBorder, lineWidth: term.borderWidth))
    }
}
