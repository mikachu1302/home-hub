import SwiftUI
import HomeHubCore

/// The Android TV blocks of custom pages (docs/DESIGN.md, "Custom pages"): pieces of tv-remote's remote screen with its
/// own keys, so they behave exactly as on the Android TV page (smooth press, haptics, the TV's own volume). The page
/// connects to the stick while it shows any of them (`ConnectWhileVisible`).
struct AndroidTvBlock: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @Environment(\.term) private var term
    let kind: BlockKind
    let onAddApp: () -> Void

    var body: some View {
        switch kind {
        case .atvApps:
            AppRow(onAddApp: onAddApp)
        case .atvPad:
            TvDirectionPad().frame(height: 250)
        case .atvKeys:
            VStack(spacing: term.crt ? 6 : 8) {
                HStack(spacing: 6) {
                    ClusterKey(label: "PWR", description: "Power, " + (vm.tvState.on.map { $0 ? "on" : "off" } ?? "state unknown"),
                               glyph: "power", key: Key.power, active: vm.tvState.on == true)
                    ClusterKey(label: "HOME", description: "Home", glyph: "home", key: Key.home)
                    ClusterKey(label: "BACK", description: "Back", glyph: "back", key: Key.back)
                    ClusterKey(label: "MENU", description: "Menu", glyph: "menu", key: Key.menu)
                }
                RemoteButton("Play or pause", key: Key.playPause, height: term.key(56), look: .primary, shape: term.square ? nil : KeyShape(radius: 28)) { color in
                    if term.crt { CrtText("PLAY / PAUSE", size: 17, color: color, glow: true) } else { Glyph(name: "play", color: color, size: 26) }
                }
            }
        case .atvVolume:
            VolumeBlock()
        case .atvNumbers:
            Keypad().frame(height: 260)
        case .atvMore:
            MoreKeysPage().frame(height: 320)
        default:
            EmptyView()
        }
    }
}

/// The volume the Android TV page shows (Home Hub): the Hisense TV's own remote reports it once this phone is paired
/// with the TV; else the TV over UPnP when it answers; else whatever the stick reports.
@MainActor
func shownVolume(_ vm: RemoteViewModel, _ remote: TvViewModel) -> Volume? {
    // The amplifier reports nothing: no level to show (AGENTS.md: show real state).
    if vm.ampTakesVolume { return nil }
    if vm.settings.tvVolume && remote.remotePaired {
        return remote.state.volume.map { Volume(level: $0, max: 100, muted: remote.state.muted == true) }
    }
    return vm.audio.map { Volume(level: $0.level, max: 100, muted: $0.muted) } ?? vm.tvState.volume
}

/// − VOL n + and mute in one row: tv-remote's volume keys (the TV's own volume when it is set up, `shownVolume`).
private struct VolumeBlock: View {
    @EnvironmentObject private var vm: RemoteViewModel
    @EnvironmentObject private var hisense: TvViewModel
    @Environment(\.term) private var term

    var body: some View {
        let volume = shownVolume(vm, hisense)
        let muted = volume?.muted == true
        let shape: KeyShape? = term.square ? nil : .round
        HStack(spacing: 8) {
            RemoteButton("Volume down", key: Key.volumeDown, height: term.key(60), repeats: true, look: .primary, shape: shape) { CrtText("−", size: 28, color: $0, bold: true) }
            Text(volume == nil ? "VOL" : muted ? "MUTED" : "VOL \(volume!.level)").font(term.font(12)).foregroundColor(term.dim)
                .lineLimit(1).frame(width: 64)
            RemoteButton("Volume up", key: Key.volumeUp, height: term.key(60), repeats: true, look: .primary, shape: shape) { CrtText("+", size: 28, color: $0, bold: true) }
            RemoteButton("Mute, " + (muted ? "on" : "off"), key: Key.volumeMute, width: term.key(60), height: term.key(60), active: muted, activeColor: term.action, shape: shape) { color in
                if term.crt { CrtText("MUTE", size: 13, color: color) } else { Glyph(name: muted ? "speaker-off" : "speaker", color: color, size: 24) }
            }
        }
    }
}
