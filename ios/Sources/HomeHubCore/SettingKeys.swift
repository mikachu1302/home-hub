import Foundation

/// Every stored setting, classified (rules: docs/SHARING.md), the same keys as Android's `SettingKeys`:
/// - household: always shared by the setup link (`Household`);
/// - preference: shared too, the receiving phone chooses whether to take them over (`Preferences`);
/// - state: app state of this phone, never shared.
/// The app stores settings only through these keys, and the switch in `kind` has no default: a new key does not
/// compile until it is classified (the tripwire Android's ShareTest is). Credentials are none of these: they live in
/// the Keychain and are only shared behind "Include passwords".
public enum SettingKey: String, CaseIterable {
    case devices = "devices"
    case outputOrder = "output_order"
    case roomOrder = "room_order"
    case irBridge = "ir_bridge"
    case lastSection = "last_section"
    case backHint = "back_hint_shown"
    case switchView = "switch_view"
    case menuOrder = "menu_order"
    case menuNames = "menu_names"
    case style = "style"
    case palette = "palette"
    case scanlines = "scanlines"
    case corners = "corners"
    case backdrop = "backdrop"
    case keySize = "key_size"
    case textSize = "text_size"
    case pages = "pages"
    case switchLayout = "switch_layout"
    case lastPage = "last_page"
    // The Android TV settings (tv-remote's), "tv/<key>" as on Android.
    case tvPaired = "tv/tvs"
    case tvActive = "tv/activeTv"
    case tvApps = "tv/apps"
    case tvAudio = "tv/audioTv"
    case tvHaptics = "tv/haptics"
    case tvSmoothPress = "tv/smoothPress"
    case tvKeepAwake = "tv/keepAwake"
    case tvTheater = "tv/theater"
    case tvVolume = "tv/tvVolume"
    case tvAmpVolume = "tv/ampVolume"
    /// iOS only: the app icon the user picked (iOS asks before every change, so it does not follow the palette).
    case appIcon = "app_icon"

    public enum Kind { case household, preference, state }

    public var kind: Kind {
        switch self {
        case .devices, .outputOrder, .roomOrder, .irBridge, .tvAudio: return .household
        case .switchView, .menuOrder, .menuNames, .style, .palette, .scanlines, .corners, .backdrop, .keySize, .textSize, .pages, .switchLayout,
             .tvApps, .tvHaptics, .tvSmoothPress, .tvKeepAwake, .tvTheater, .tvVolume, .tvAmpVolume: return .preference
        case .lastSection, .backHint, .lastPage, .tvPaired, .tvActive, .appIcon: return .state
        }
    }

    public static func of(_ kind: Kind) -> Set<SettingKey> { Set(allCases.filter { $0.kind == kind }) }
}
