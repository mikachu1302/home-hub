import SwiftUI
import UIKit
import HomeHubCore

/// Which colour a key speaks in: plain, "alive" (plus/minus, play) or the action colour (OK, mic).
enum Look { case normal, primary, action }

/// Set while a page of the remote is being swiped: a touch that started on a key must then not press it.
@MainActor
final class PageDragState: ObservableObject {
    @Published var dragging = false
}

enum Haptics {
    private static let generator = UIImpactFeedbackGenerator(style: .light)
    static func tap() { generator.impactOccurred() }
}

/// One key of the TV remote: tv-remote's `RemoteButton`, drawn and touched like every other key (`KeyButton`). Fires on
/// press (not release) so it feels immediate. With `repeats`, holding it keeps the key going: "smooth press" holds the
/// key down on the TV like a physical remote, otherwise a key press is repeated. With `hold` the key is always held down
/// on the TV for as long as it is touched (OK: a long press opens an app's options). A nil `keyCode` makes it a plain button
/// (`onClick` on release, `onDown`/`onUp` for hold actions such as the mic).
struct RemoteButton<Content: View>: View {
    @EnvironmentObject private var vm: RemoteViewModel

    let description: String
    var keyCode: Int?
    var width: CGFloat?
    var height: CGFloat?
    var repeats: Bool
    var hold: Bool
    var look: Look
    var active: Bool
    var activeColor: Color?
    var strong: Bool
    var ghost: Bool
    var shape: KeyShape?
    var onClick: (() -> Void)?
    var onDown: (() -> Void)?
    var onUp: (() -> Void)?
    @ViewBuilder var content: (Color) -> Content

    init(
        _ description: String, key keyCode: Int? = nil, width: CGFloat? = nil, height: CGFloat? = nil,
        repeats: Bool = false, hold: Bool = false, look: Look = .normal, active: Bool = false, activeColor: Color? = nil,
        strong: Bool = false, ghost: Bool = false, shape: KeyShape? = nil,
        onClick: (() -> Void)? = nil, onDown: (() -> Void)? = nil, onUp: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Color) -> Content
    ) {
        self.description = description; self.keyCode = keyCode; self.width = width; self.height = height
        self.repeats = repeats; self.hold = hold; self.look = look; self.active = active; self.activeColor = activeColor
        self.strong = strong; self.ghost = ghost; self.shape = shape
        self.onClick = onClick; self.onDown = onDown; self.onUp = onUp; self.content = content
    }

    var body: some View {
        let smooth = hold || repeats && vm.settings.smoothPress
        let holds = keyCode != nil || onDown != nil || onUp != nil
        KeyButton(
            description: description, width: width, height: height, repeats: repeats && !smooth, look: look, active: active,
            activeColor: activeColor, strong: strong, ghost: ghost, shape: shape,
            onPress: holds ? { repeated in
                if repeated {
                    if let keyCode { vm.press(keyCode) }
                } else {
                    onDown?()
                    if let keyCode { vm.press(keyCode, smooth ? .startLong : .short) }
                }
            } : nil,
            onRelease: holds ? {
                if smooth, let keyCode { vm.press(keyCode, .endLong) }
                onUp?()
            } : nil,
            onTap: holds ? {
                onDown?()
                if let keyCode { vm.press(keyCode) }
                onUp?()
            } : nil,
            onClick: onClick,
            content: content
        )
    }
}

extension Color {
    /// This colour (with its alpha) drawn over `background`, as one opaque colour.
    func overBackground(_ background: Color) -> Color {
        let top = UIColor(self), bottom = UIColor(background)
        var (tr, tg, tb, ta): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        top.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
        bottom.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return Color(.sRGB, red: tr * ta + br * (1 - ta), green: tg * ta + bg * (1 - ta), blue: tb * ta + bb * (1 - ta), opacity: 1)
    }
}

/// An app's tile: its logo when we have one (brand colours in the glass style, the palette's "alive" colour with a
/// faint glow in the CRT style), else its initials. `current` marks the app that is open on the TV.
struct AppTile: View {
    @Environment(\.term) private var term
    let name: String
    var size: CGFloat = 58
    var current = false

    var body: some View {
        let shape = term.square ? KeyShape.square : KeyShape(radius: size * 0.3)
        ZStack {
            if let logo = appLogos[name] {
                let color: Color = term.crt
                    ? (current ? term.action : term.primary)
                    : (logo.brand.map { Color(hex: $0) } ?? term.text)
                LogoMark(logo: logo, color: color, halo: term.crt)
                    .padding(size * 0.26)
            } else {
                let initials = String(name.filter { $0.isLetter || $0.isNumber }.prefix(2)).capitalizedFirst
                Text(initials)
                    .font(term.font(18, bold: true))
                    .foregroundColor(term.crt ? (current ? term.action : term.primary) : term.soft)
            }
        }
        .frame(width: size, height: size)
        .pane(shape, glowColor: current ? term.action : nil)
    }
}

extension String {
    /// The first letter in upper case, the rest as it is.
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Lays its children out left to right and wraps them onto new lines, like a flow of words.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins = [CGPoint]()
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}
