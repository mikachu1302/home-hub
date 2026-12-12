import Foundation
import HomeHubCore

/// A demo mode for screenshots and UI tests: no network, made-up devices, a made-up TV, and the page, style and
/// palette taken from launch arguments (`-demo YES -demoSection SWITCHES -demoStyle glass -demoPalette pride`).
/// Every value here is made up.
enum Demo {
    private static var defaults: UserDefaults { .standard }

    static var enabled: Bool { defaults.bool(forKey: "demo") }
    /// A `Section` raw value (MENU, SWITCHES, AMP, TV, TV_IR, HDMI, SETTINGS, PAGE).
    static var section: AppSection { AppSection(rawValue: defaults.string(forKey: "demoSection") ?? "") ?? .menu }
    /// A Settings page by name ("Devices", "IR Bridge", "Remote", "TV", "Android TV", "Look", "Share", "App icon").
    static var settingsPage: String? { defaults.string(forKey: "demoSettings") }
    /// The Android TV page's screen: remote (default), find, pairing.
    static var tvScreen: String { defaults.string(forKey: "demoTv") ?? "remote" }
    static var tvPage: Int { defaults.integer(forKey: "demoTvPage") }
    /// The TV page's screen: remote (default), standby, pairing, setup (not paired yet).
    static var hisenseScreen: String { defaults.string(forKey: "demoHisense") ?? "remote" }
    /// The TV page's pad page: 0 the D-pad, 1 the inputs.
    static var hisensePage: Int { defaults.integer(forKey: "demoHisensePage") }
    static var stickOn: Bool { defaults.object(forKey: "demoStickOn") == nil ? true : defaults.bool(forKey: "demoStickOn") }
    static var editing: Bool { defaults.bool(forKey: "demoEdit") }
    static var importDialog: Bool { defaults.bool(forKey: "demoImport") }
    static var outputSheet: Bool { defaults.bool(forKey: "demoOutput") }

    static var style: UiStyle? { defaults.string(forKey: "demoStyle").flatMap { $0 == "crt" ? .crt : $0 == "glass" ? .glass : nil } }
    static var palette: String? { defaults.string(forKey: "demoPalette") }
    /// `-demoCorners round|square` (default: follow the style).
    static var corners: Corners? { defaults.string(forKey: "demoCorners").flatMap(Corners.init(rawValue:)) }
    /// `-demoBackdrop plain|black`, `-demoKeySize small|large`, `-demoTextSize small|large`.
    static var backdrop: Backdrop? { defaults.string(forKey: "demoBackdrop").flatMap(Backdrop.init(rawValue:)) }
    static var keySize: KeySize? { defaults.string(forKey: "demoKeySize").flatMap(KeySize.init(rawValue:)) }
    static var textSize: TextSize? { defaults.string(forKey: "demoTextSize").flatMap(TextSize.init(rawValue:)) }
    static var switchView: SwitchView? { defaults.string(forKey: "demoView") == "all" ? .all : nil }
    static var switchLayout: SwitchLayout? { defaults.string(forKey: "demoLayout") == "grid" ? .grid : nil }


    static let devices: [SavedDevice] = [
        SavedDevice(id: "shellyplus2pm-000000000001", address: "192.0.2.11", app: "Plus2PM", gen: 2, channels: 2,
                    outputs: [0: OutputPrefs(name: "Ceiling", room: "Living room", icon: "ceiling"),
                              1: OutputPrefs(name: "LED strip", room: "Living room", icon: "strip")]),
        SavedDevice(id: "shellyplus1pm-000000000002", address: "192.0.2.12", app: "Plus1PM", gen: 2, channels: 1,
                    outputs: [0: OutputPrefs(name: "Lamp", room: "Bedroom", icon: "lamp")]),
        SavedDevice(id: "shellyplugmg3-000000000003", address: "192.0.2.13", app: "PlugMG3", gen: 3, channels: 1,
                    outputs: [0: OutputPrefs(name: "Fan", room: "", icon: "fan")]),
    ]

    static let statuses: [String: [SwitchStatus]] = [
        "shellyplus2pm-000000000001": [SwitchStatus(channel: 0, on: true, watts: 7.6, voltage: 230.1), SwitchStatus(channel: 1, on: false, watts: 0, voltage: 230.1)],
        "shellyplus1pm-000000000002": [SwitchStatus(channel: 0, on: false, watts: 0, voltage: 229.8)],
        "shellyplugmg3-000000000003": [SwitchStatus(channel: 0, on: true, watts: 31.2, voltage: 230.4)],
    ]

    static func config(_ channel: Int) -> SwitchConfig {
        SwitchConfig(channel: channel, autoOff: channel == 0, autoOffDelay: 420, autoOn: false, autoOnDelay: 60)
    }

    static let page = CustomPage(id: "demo1", title: "Movie night", sections: [
        PageSection([
            Block(.action, action: Action(id: "a1", name: "All on", steps: [Step(.stickOn), Step(.tvWake), Step(.wait, seconds: 1), Step(.ir, key: "Amp Power")])),
            Block(.action, action: Action(id: "a2", name: "Streaming", steps: [
                Step(.tvWake), Step(.tvInput, key: "HDMI2", name: "Streaming box"), Step(.tvKey, key: "KEY_MUTE"), Step(.tvOff),
            ])),
            Block(.ampVolume),
            Block(.hdmi),
            Block(.switchOutput, output: "shellyplus2pm-000000000001/1"),
        ]),
        PageSection([Block(.atvPad), Block(.atvVolume)]),
        PageSection([Block(.tvIrPad), Block(.tvIrKeys), Block(.tvIrVolume)]),
    ])

    /// A made-up setup link for the import dialog's screenshot.
    static var importLink: String {
        SetupShare.toLink(SharedSetup(household: Household(devices: devices, outputOrder: [], roomOrder: ["Living room"]),
                                      preferences: Preferences(switchView: .all, appearance: Appearance(style: .glass, palette: "pride", scanlines: true))))
    }

    /// The demo's settings, in memory: the made-up devices, bridge, TV, stick and page, and the look from the launch
    /// arguments. The app runs on them like on real ones; nothing is written to the phone.
    static func store() -> Store {
        let s = Store(file: nil)
        s.household = Household(devices: devices, outputOrder: [], roomOrder: ["Living room"], irBridge: "192.0.2.20", tv: audioTv)
        s.pages = [page]
        s.appearance = Appearance(style: style ?? .crt, palette: palette ?? "neon", scanlines: true, corners: corners ?? .auto,
                                 backdrop: backdrop ?? .glow, keySize: keySize ?? .normal, textSize: textSize ?? .normal)
        s.switchView = switchView ?? .rooms
        s.switchLayout = switchLayout ?? .list
        s.lastPage = page.id
        s.backHintShown = true
        s.pairedTvs = [tv]
        return s
    }

    static let tv = PairedTv(name: "Living room stick", host: "192.0.2.10", pin: "demo")
    static let audioTv = AudioTv(name: "Living Room TV", host: "192.0.2.20", port: 38400, control: "/ctl/rc", mac: "02:00:00:00:00:01")

    /// The Hisense TV's inputs as it would list them (made up): three with the names a user gave them on the TV.
    static let hisenseSources = [
        VidaaSource(id: "TV", name: "TV", displayName: "TV"),
        VidaaSource(id: "HDMI1", name: "HDMI1", displayName: "Console"),
        VidaaSource(id: "HDMI2", name: "HDMI2", displayName: "Streaming box"),
        VidaaSource(id: "HDMI3", name: "HDMI3", displayName: "HDMI3"),
        VidaaSource(id: "AV", name: "AV", displayName: "AV"),
    ]

    /// What the made-up Hisense TV "reported": on, an input in use, a volume; or in standby.
    static var hisenseState: VidaaTvState {
        if hisenseScreen == "standby" { return VidaaTvState(on: false, volume: 18, muted: false, sources: hisenseSources) }
        return VidaaTvState(on: true, sourceId: "HDMI1", showing: "Console", volume: 18, muted: false, sources: hisenseSources)
    }

    static var state: TvState {
        stickOn ? TvState(on: true, appPackage: "com.google.android.youtube.tv", appLabel: "YouTube") : TvState(on: false)
    }
}

/// Everything demo mode "sent", in order (IR bridge names, the stick's key codes, the TV's keys and inputs, action
/// steps): what the UI tests read.
@MainActor
final class DemoLog: ObservableObject {
    static let shared = DemoLog()
    @Published var keys = [String]()
}
