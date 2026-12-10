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
/// the middle taking the space left; at the bottom the VOL rocker on the left and the keys beside it. Without an IR
/// Bridge its keys are disabled; `cluster` disables its own IR keys (the TV page's Wake works without the bridge).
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
    @ViewBuilder let cluster: (_ ready: Bool) -> Cluster

    var body: some View {
        let ready = !vm.irBridge.isEmpty
        VStack(spacing: 12) {
            PageHeader(title, status: irStatusText(vm.irStatus, ready: ready), statusColor: irStatusColor(vm.irStatus, term)) {
                HeaderKey(description: power.label, crtText: "PWR", glyph: "power", onPress: { vm.press(power) }).disabled(!ready)
            }
            if !ready { Notice(text: "Set up the IR Bridge in Settings first.") }
            pad().frame(maxWidth: .infinity, maxHeight: .infinity).disabled(!ready)
            if !grouped {
                HStack(alignment: .center, spacing: 8) {
                    IrRocker(title: "VOL", up: volumeUp, down: volumeDown, height: term.crt ? 184 : 188).disabled(!ready)
                    VStack(spacing: term.crt ? 6 : 8) { cluster(ready) }.frame(maxWidth: .infinity)
                }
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
               pad: { AmpGroup() }, cluster: { _ in EmptyView() })
    }
}

/// The amp's controls as one group: the VOL rocker with Mute below it, the input as an upright rocker beside them
/// (up = next, down = previous; no repeat).
private struct AmpGroup: View {
    @Environment(\.term) private var term

    var body: some View {
        let rocker: CGFloat = term.crt ? 184 : 188
        let mute: CGFloat = term.crt ? 56 : 60
        let gap: CGFloat = 14
        HStack(alignment: .top, spacing: 20) {
            VStack(spacing: gap) {
                IrRocker(title: "VOL", up: AmpKeys.volumeUp, down: AmpKeys.volumeDown, height: rocker)
                IrKeyButton(key: AmpKeys.mute, crtText: "MUTE", glyph: "speaker-off", width: term.crt ? rockerWidth(term) : mute, height: mute,
                            shape: term.crt ? nil : .round)
            }
            IrRocker(title: "Input", up: AmpKeys.inputNext, down: AmpKeys.inputPrevious, height: rocker + gap + mute, arrows: true)
        }
    }
}

private func rockerWidth(_ term: TermTheme) -> CGFloat { term.crt ? 72 : 74 }

/// TV over IR: Power in the header; the dial in the middle (arrows and OK, for the input menu); at the bottom the VOL
/// rocker, Wake (Wake-on-LAN, from deep standby), Mute and Back, and Source as the wide key.
struct TvIrScreen: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let onWake: () -> Void

    var body: some View {
        IrPage(title: vm.title(.tvIr), power: TvIrKeys.power, volumeUp: TvIrKeys.volumeUp, volumeDown: TvIrKeys.volumeDown, pad: {
            IrDirectionPad()
        }, cluster: { ready in
            HStack(spacing: 6) {
                // Wake-on-LAN (tv-remote's "TV on"): not IR, a packet to the TV's MAC address (Settings > TV).
                KeyButton(description: "Wake the TV (Wake-on-LAN)", height: 60, look: .primary, shape: term.crt ? nil : KeyShape(radius: 30), onClick: onWake) { color in
                    Text(term.crt ? "WAKE" : "Wake").font(term.font(term.crt ? 18 : 16, bold: !term.crt)).foregroundColor(color).lineLimit(1)
                }
                IrClusterKey(key: TvIrKeys.mute, crtText: "MUTE", glyph: "speaker-off").disabled(!ready)
                IrClusterKey(key: TvIrKeys.back, crtText: "BACK", glyph: "back").disabled(!ready)
            }
            IrKeyButton(key: TvIrKeys.source, crtText: "SOURCE", glyph: nil, height: 56, glassText: "Source", look: .primary,
                        fontSize: 17, shape: term.crt ? nil : KeyShape(radius: 28))
                .disabled(!ready)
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
private struct HdmiGrid: View {
    @Environment(\.term) private var term

    var body: some View {
        let gap: CGFloat = term.crt ? 8 : 12
        let keys = HdmiKeys.inputs + [HdmiKeys.next]
        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { col in
                        let i = row * 2 + col
                        let next = keys[i] == HdmiKeys.next
                        IrKeyButton(key: keys[i], crtText: next ? "NEXT" : "\(i + 1)", glyph: nil, glassText: next ? "Next" : nil,
                                    look: next ? .primary : .normal, fontSize: next ? 20 : 30,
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
    var glassText: String?

    var body: some View {
        if term.crt || glyph == nil {
            IrKeyButton(key: key, crtText: crtText, glyph: glyph, height: 60, glassText: glassText, shape: term.crt ? nil : KeyShape(radius: 30))
        } else {
            IrKeyButton(key: key, crtText: crtText, glyph: glyph, width: 60, height: 60, shape: .round).frame(maxWidth: .infinity)
        }
    }
}

/// An IR key that repeats while held: "+" or "−", or with `arrow` ("up", "down", "left", "right") a triangle (CRT) or
/// a chevron (glass).
struct IrRepeatKey: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term
    let key: IrKey
    var text = ""
    var arrow: String?
    var width: CGFloat?
    var height: CGFloat? = 64
    var size: CGFloat = 32
    var shape: KeyShape?
    var ghost = false
    var repeats = true

    var body: some View {
        KeyButton(description: key.label, width: width, height: height, repeats: repeats, repeatEvery: irRepeatMs, look: arrow == nil ? .primary : .normal,
                  ghost: ghost, shape: shape ?? (term.crt ? nil : .round), identifier: "ir-" + key.bridgeName,
                  onPress: { vm.press(key, repeated: $0) }) { color in
            if let arrow {
                if term.crt { Solid(name: "tri-" + arrow, color: color, size: size) } else { Glyph(name: arrow, color: color, size: size, strokeWidth: 2.4) }
            } else {
                Text(text).font(term.font(size, bold: true)).foregroundColor(color).textGlow(color, on: term.crt)
            }
        }
    }
}

/// tv-remote's rocker for IR keys: + on top, − below, both repeating while held; with `arrows`, the amp's input as
/// arrows that do not repeat.
private struct IrRocker: View {
    @Environment(\.term) private var term
    let title: String
    let up: IrKey
    let down: IrKey
    let height: CGFloat
    var arrows = false

    var body: some View {
        RockerFrame(title: title, width: rockerWidth(term), height: height) { top, keyHeight, shape in
            if arrows {
                IrRepeatKey(key: top ? up : down, arrow: top ? "up" : "down", height: keyHeight, size: 28, shape: shape, repeats: false)
            } else {
                IrRepeatKey(key: top ? up : down, text: top ? "+" : "−", height: keyHeight, size: 40, shape: shape)
            }
        }
    }
}

/// A volume pair side by side (− VOL +) for custom-page blocks; both repeat while held.
struct IrVolumeRow: View {
    @Environment(\.term) private var term
    let down: IrKey
    let up: IrKey

    var body: some View {
        HStack(spacing: 8) {
            IrRepeatKey(key: down, text: "−", size: 30)
            TText("VOL", size: 12, color: term.dim)
            IrRepeatKey(key: up, text: "+", size: 30)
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

/// The TV's arrows and OK over IR, in the current style; arrows repeat while held.
struct IrDirectionPad: View {
    @EnvironmentObject private var vm: HomeModel
    @Environment(\.term) private var term

    var body: some View {
        DirectionPad { direction, size in
            IrRepeatKey(key: irKey(direction), arrow: direction.rawValue, width: size, height: size, size: term.crt ? 30 : 32,
                        shape: term.crt ? nil : .round, ghost: !term.crt)
        } ok: { size in
            KeyButton(description: "OK", width: size, height: size, look: .action, strong: true, shape: term.crt ? nil : .round,
                      identifier: "ir-" + TvIrKeys.ok.bridgeName, onPress: { _ in vm.press(TvIrKeys.ok) }) { color in
                Text("OK").font(term.font(term.crt ? 26 : 22, bold: true)).foregroundColor(color).textGlow(color, on: term.crt)
            }
        }
    }

    private func irKey(_ d: PadDirection) -> IrKey {
        switch d {
        case .up: return TvIrKeys.up
        case .down: return TvIrKeys.down
        case .left: return TvIrKeys.left
        case .right: return TvIrKeys.right
        }
    }
}
