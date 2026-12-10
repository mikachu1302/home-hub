import SwiftUI
import HomeHubCore

/// Repeats of a held IR key: slower than tv-remote's 150 ms, the bridge needs about 0.1 to 0.3 s per key.
let irRepeatMs: UInt64 = 200

/// Above this a press counts as slow (the bridge normally answers in about 0.1 to 0.3 s).
private let slowMs = 1000

/// The last key's fate in one line: a mark and words, not colour alone.
func irStatusText(_ status: IrStatus?, ready: Bool) -> String {
    switch status {
    case nil: return ready ? "Through the IR Bridge" : "IR Bridge not set up yet"
    case .sending(let k): return "Sending \(k.label)…"
    case .sent(let k, let ms): return "✓ \(k.label) sent · " + (ms < slowMs ? "\(ms) ms" : String(format: "slow (%.1f s)", Double(ms) / 1000))
    case .failed(let k, let reason): return "✗ \(k.label) not sent: \(reason)"
    }
}

func irStatusColor(_ status: IrStatus?, _ term: TermTheme) -> Color {
    switch status {
    case .sent(_, let ms): return ms < slowMs ? term.primary : term.warn
    case .failed: return term.warn
    default: return term.dim
    }
}

/// The IR pages, laid out like tv-remote's remote screen (docs/DESIGN.md): its header with Power; the main control in
/// the middle taking the space left; at the bottom the VOL rocker on the left and the keys beside it.
private struct IrPage<Pad: View, Cluster: View>: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let title: String
    let power: IrKey
    let volumeUp: IrKey
    let volumeDown: IrKey
    /// `pad` is the whole control group, centred on the page (the amp page); no bottom row.
    var grouped = false
    @ViewBuilder let pad: () -> Pad
    @ViewBuilder let cluster: () -> Cluster

    var body: some View {
        let ready = !vm.irBridge.isEmpty
        VStack(spacing: 12) {
            PageHeader(title, status: irStatusText(vm.irStatus, ready: ready), statusColor: irStatusColor(vm.irStatus, term)) {
                HeaderKey(description: power.label, crtText: "PWR", glyph: "power", onPress: { vm.press(power) }).disabled(!ready)
            }
            if !ready { Notice(text: "Set up the IR Bridge in Settings first.") }
            if grouped {
                pad().frame(maxWidth: .infinity, maxHeight: .infinity).disabled(!ready)
            } else {
                pad().frame(maxWidth: .infinity, maxHeight: .infinity).disabled(!ready)
                HStack(alignment: .center, spacing: 8) {
                    IrRocker(title: "VOL", up: volumeUp, down: volumeDown, width: term.crt ? 72 : 74, height: term.crt ? 184 : 188)
                    VStack(spacing: term.crt ? 6 : 8) { cluster() }.frame(maxWidth: .infinity)
                }
                .disabled(!ready)
            }
        }
        .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 24, trailing: 16))
    }
}

/// Amp page: Power in the header; the VOL rocker with Mute below and the input rocker beside them, one centred group.
/// IR is one-way, so no key shows a power, volume or mute state (AGENTS.md).
struct AmpScreen: View {
    @EnvironmentObject private var vm: HomeModel
    var body: some View {
        IrPage(title: vm.title(.amp), power: AmpKeys.power, volumeUp: AmpKeys.volumeUp, volumeDown: AmpKeys.volumeDown, grouped: true,
               pad: { AmpGroup() }, cluster: { EmptyView() })
    }
}

/// The amp's controls as one group: the VOL rocker with Mute below it, the input as an upright rocker beside them.
struct AmpGroup: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term

    var body: some View {
        let width: CGFloat = term.crt ? 72 : 74
        let rocker: CGFloat = term.crt ? 184 : 188
        let mute: CGFloat = term.crt ? 56 : 60
        let gap: CGFloat = 14
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: gap) {
                IrRocker(title: "VOL", up: AmpKeys.volumeUp, down: AmpKeys.volumeDown, width: width, height: rocker)
                IrKeyButton(key: AmpKeys.mute, crtText: "MUTE", glyph: "speaker-off", width: term.crt ? width : mute, height: mute,
                            shape: term.crt ? nil : .round)
            }
            InputRocker(width: width, height: rocker + gap + mute)
        }
    }
}

/// The amp's input as an upright rocker, drawn like the VOL rocker: next on top, previous below. No repeat.
private struct InputRocker: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let keyHeight = (height - 40) / 2
        if term.crt {
            VStack {
                KeyButton(description: AmpKeys.inputNext.label, height: keyHeight, onPress: { _ in vm.press(AmpKeys.inputNext) }) { Solid(name: "tri-up", color: $0, size: 26) }
                Spacer(minLength: 0)
                TText("INPUT", size: 14, color: term.dim)
                Spacer(minLength: 0)
                KeyButton(description: AmpKeys.inputPrevious.label, height: keyHeight, onPress: { _ in vm.press(AmpKeys.inputPrevious) }) { Solid(name: "tri-down", color: $0, size: 26) }
            }
            .frame(width: width, height: height)
        } else {
            VStack {
                KeyButton(description: AmpKeys.inputNext.label, height: keyHeight - 8, shape: KeyShape(radius: width / 2), onPress: { _ in vm.press(AmpKeys.inputNext) }) {
                    Glyph(name: "up", color: $0, size: 28, strokeWidth: 2.4)
                }
                Spacer(minLength: 0)
                TText("Input", size: 11, color: term.dim)
                Spacer(minLength: 0)
                KeyButton(description: AmpKeys.inputPrevious.label, height: keyHeight - 8, shape: KeyShape(radius: width / 2), onPress: { _ in vm.press(AmpKeys.inputPrevious) }) {
                    Glyph(name: "down", color: $0, size: 28, strokeWidth: 2.4)
                }
            }
            .padding(6)
            .frame(width: width, height: height)
            .pane(KeyShape(radius: width / 2))
        }
    }
}

/// TV over IR: Power in the header; the dial in the middle (arrows and OK, for the input menu); at the bottom the VOL
/// rocker, Wake (Wake-on-LAN, from deep standby), Mute and Back, and Source as the wide key.
struct TvIrScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let onWake: () -> Void

    var body: some View {
        IrPage(title: vm.title(.tvIr), power: TvIrKeys.power, volumeUp: TvIrKeys.volumeUp, volumeDown: TvIrKeys.volumeDown, pad: {
            DPad { key, repeated in vm.press(key, repeated: repeated) }
        }, cluster: {
            HStack(spacing: 6) {
                // Wake-on-LAN (tv-remote's "TV on"): not IR, a network packet to the TV's MAC address (Settings > TV).
                KeyButton(description: "Wake the TV (Wake-on-LAN)", height: 60, look: .primary, shape: term.crt ? nil : KeyShape(radius: 30), onClick: onWake) { color in
                    Text(term.crt ? "WAKE" : "Wake").font(term.font(term.crt ? 18 : 16, bold: !term.crt)).foregroundColor(color).lineLimit(1)
                }
                IrClusterKey(key: TvIrKeys.mute, crtText: "MUTE", glyph: "speaker-off")
                IrClusterKey(key: TvIrKeys.back, crtText: "BACK", glyph: "back")
            }
            IrKeyButton(key: TvIrKeys.source, crtText: "SOURCE", glyph: nil, height: 56, glassText: "Source", look: .primary,
                        fontSize: 17, shape: term.crt ? nil : KeyShape(radius: 28))
        })
    }
}

/// The HDMI switch (its own IR remote): five inputs and "next", as large keys.
struct HdmiScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term

    var body: some View {
        let ready = !vm.irBridge.isEmpty
        VStack(spacing: 16) {
            PageHeader(vm.title(.hdmi), status: irStatusText(vm.irStatus, ready: ready), statusColor: irStatusColor(vm.irStatus, term))
            if !ready { Notice(text: "Set up the IR Bridge in Settings first.") }
            HdmiGrid().frame(maxHeight: 420).disabled(!ready)
            Spacer(minLength: 0)
        }
        .padding(.init(top: Dimens.topPadding, leading: 16, bottom: 24, trailing: 16))
    }
}

/// The five HDMI inputs and "next", two to a row. On a flag palette the inputs take the flag's colours.
struct HdmiGrid: View {
    @Environment(\.term) private var term
    var compact = false

    var body: some View {
        let gap: CGFloat = term.crt ? 8 : 12
        let keys = HdmiKeys.inputs + [HdmiKeys.next]
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { col in
                        let i = row * 2 + col
                        let key = keys[i]
                        let next = key == HdmiKeys.next
                        IrKeyButton(key: key, crtText: next ? "NEXT" : "\(i + 1)", glyph: nil, height: compact ? 56 : nil,
                                    glassText: next ? "Next" : "\(i + 1)", look: next ? .primary : .normal, fontSize: next ? 20 : 30,
                                    tint: !next && term.palette.stripes != nil ? term.accent(i) : nil)
                    }
                }
            }
        }
    }
}

/// An IR key with a text label in the CRT style and, where there is one, an icon in the glass style.
struct IrKeyButton: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let key: IrKey
    let crtText: String
    let glyph: String?
    var width: CGFloat?
    var height: CGFloat?
    var glassText: String?
    var look: Look = .normal
    var fontSize: CGFloat = 16
    var shape: KeyShape?
    var tint: Color?

    var body: some View {
        KeyButton(description: key.label, width: width, height: height, look: look, tint: tint, shape: shape,
                  identifier: "ir-" + key.bridgeName, onPress: { _ in vm.press(key) }) { color in
            if !term.crt, let glyph {
                Glyph(name: glyph, color: color, size: 26)
            } else if term.crt {
                Text(crtText).font(term.font(fontSize + 2)).foregroundColor(color).lineLimit(1)
            } else {
                Text(glassText ?? crtText).font(term.font(fontSize, bold: true)).foregroundColor(color).lineLimit(1)
            }
        }
    }
}

/// tv-remote's cluster key for IR: a wide text key in the CRT style, a round icon key in the glass style.
struct IrClusterKey: View {
    @Environment(\.term) private var term
    let key: IrKey
    let crtText: String
    let glyph: String?

    var body: some View {
        if term.crt || glyph == nil {
            IrKeyButton(key: key, crtText: crtText, glyph: glyph, height: 60, shape: term.crt ? nil : KeyShape(radius: 30))
        } else {
            IrKeyButton(key: key, crtText: crtText, glyph: glyph, width: 60, height: 60, shape: .round).frame(maxWidth: .infinity)
        }
    }
}

/// tv-remote's rocker for IR keys: + on top, − below, both repeat while held.
struct IrRocker: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let title: String
    let up: IrKey
    let down: IrKey
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        let keyHeight = (height - 40) / 2
        if term.crt {
            VStack(spacing: 0) {
                key(up, "+", keyHeight, nil)
                Spacer(minLength: 0)
                TText(title, size: 14, color: term.dim)
                Spacer(minLength: 0)
                key(down, "−", keyHeight, nil)
            }
            .frame(width: width, height: height)
        } else {
            VStack(spacing: 0) {
                key(up, "+", keyHeight - 8, KeyShape(radius: width / 2))
                Spacer(minLength: 0)
                TText(title, size: 12, color: term.dim)
                Spacer(minLength: 0)
                key(down, "−", keyHeight - 8, KeyShape(radius: width / 2))
            }
            .padding(8)
            .frame(width: width, height: height)
            .pane(KeyShape(radius: width / 2))
        }
    }

    private func key(_ k: IrKey, _ text: String, _ h: CGFloat, _ shape: KeyShape?) -> some View {
        KeyButton(description: k.label, height: h, repeats: true, repeatEvery: irRepeatMs, look: .primary, shape: shape,
                  identifier: "ir-" + k.bridgeName, onPress: { vm.press(k, repeated: $0) }) { color in
            Text(text).font(term.font(40, bold: true)).foregroundColor(color).glowIf(term.crt, color)
        }
    }
}

/// A volume pair side by side (− VOL +) for custom-page blocks; both repeat while held.
struct IrVolumeRow: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let down: IrKey
    let up: IrKey

    var body: some View {
        HStack(spacing: 8) {
            key(down, "−")
            TText("VOL", size: 12, color: term.dim)
            key(up, "+")
        }
    }

    private func key(_ k: IrKey, _ text: String) -> some View {
        KeyButton(description: k.label, height: 64, repeats: true, repeatEvery: irRepeatMs, look: .primary, shape: term.crt ? nil : .round,
                  identifier: "ir-" + k.bridgeName, onPress: { vm.press(k, repeated: $0) }) { color in
            Text(text).font(term.font(30, bold: true)).foregroundColor(color).glowIf(term.crt, color)
        }
    }
}

struct Notice: View {
    @Environment(\.term) private var term
    let text: String
    var body: some View {
        TText("⚠ " + text, size: 14).padding(Dimens.rowPadding).frame(maxWidth: .infinity, alignment: .leading).pane(glowColor: term.warn)
    }
}

enum PadKey: String { case up = "Up", down = "Down", left = "Left", right = "Right", ok = "OK" }

private func irKey(_ k: PadKey) -> IrKey {
    switch k {
    case .up: return TvIrKeys.up
    case .down: return TvIrKeys.down
    case .left: return TvIrKeys.left
    case .right: return TvIrKeys.right
    case .ok: return TvIrKeys.ok
    }
}

/// The D-pad for the TV's IR keys in the current style: a cross of square keys (CRT) or a round dial (glass). Arrows
/// repeat while held.
struct DPad: View {
    @Environment(\.term) private var term
    let onKey: (IrKey, Bool) -> Void

    var body: some View {
        GeometryReader { proxy in
            if term.crt {
                let cell = max(40, min(92, (proxy.size.height - 12) / 3, (proxy.size.width - 12) / 3))
                VStack(spacing: 6) {
                    arrow(.up, "tri-up", cell, crt: true)
                    HStack(spacing: 6) {
                        arrow(.left, "tri-left", cell, crt: true)
                        KeyButton(description: "OK", width: cell, height: cell, look: .action, strong: true, identifier: "ir-TV OK", onPress: { _ in onKey(irKey(.ok), false) }) {
                            Text("OK").font(term.font(26, bold: true)).foregroundColor($0).glowIf(true, $0)
                        }
                        arrow(.right, "tri-right", cell, crt: true)
                    }
                    arrow(.down, "tri-down", cell, crt: true)
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                let dial = max(120, min(272, proxy.size.height - 16, proxy.size.width - 16))
                let s = dial / 272
                let stripes = term.palette.stripes ?? []
                let colours: [UInt32] = stripes.count >= 2 ? stripes + [stripes[0]] : [term.palette.primary, term.palette.action, term.palette.primary]
                ZStack {
                    Circle().stroke(term.action.opacity(0.10), lineWidth: 16).padding(-2)
                    Circle().stroke(term.primary.opacity(0.10), lineWidth: 8).padding(2)
                    Circle().fill(RadialGradient(colors: [term.surface, term.bg], center: .center, startRadius: 0, endRadius: dial / 2)).padding(2)
                    Circle().strokeBorder(AngularGradient(colors: colours.map { Color(hex: $0) }, center: .center), lineWidth: 4).padding(2)
                    arrow(.up, "up", 64 * s, crt: false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 10 * s)
                    arrow(.down, "down", 64 * s, crt: false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10 * s)
                    arrow(.left, "left", 64 * s, crt: false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.leading, 10 * s)
                    arrow(.right, "right", 64 * s, crt: false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).padding(.trailing, 10 * s)
                    KeyButton(description: "OK", width: 100 * s, height: 100 * s, look: .action, strong: true, shape: .round, identifier: "ir-TV OK",
                              onPress: { _ in onKey(irKey(.ok), false) }) {
                        Text("OK").font(term.font(22, bold: true)).foregroundColor($0)
                    }
                }
                .frame(width: dial, height: dial)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
        }
    }

    private func arrow(_ k: PadKey, _ glyph: String, _ size: CGFloat, crt: Bool) -> some View {
        KeyButton(description: k.rawValue, width: size, height: size, repeats: true, repeatEvery: irRepeatMs, ghost: !crt, shape: crt ? nil : .round,
                  identifier: "ir-" + irKey(k).bridgeName, onPress: { onKey(irKey(k), $0) }) { color in
            if crt { Solid(name: glyph, color: color, size: 30) } else { Glyph(name: glyph, color: color, size: 32, strokeWidth: 2.4) }
        }
    }
}
