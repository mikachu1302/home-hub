import Foundation

/// A key on the IR Bridge. [bridgeName] must match a button `name` in esphome/atom-lite-ir.yaml exactly: the bridge
/// addresses buttons by name (docs/PROTOCOLS.md; spec/fixtures/ir-keys.json).
public struct IrKey: Equatable, Hashable {
    public let label: String
    public let bridgeName: String
    public init(_ label: String, _ bridgeName: String) { self.label = label; self.bridgeName = bridgeName }
}

/// The bridge's web login (a credential: Keychain only, shared only behind "Include passwords").
public struct BridgeLogin: Equatable, CustomStringConvertible {
    public let user: String
    public let password: String
    public init(user: String, password: String) { self.user = user; self.password = password }
    public var description: String { "BridgeLogin(\(user), ***)" }
}

/// The amp keys the bridge defines; all confirmed on the A-9050.
public enum AmpKeys {
    public static let power = IrKey("Power", "Amp Power")
    public static let mute = IrKey("Mute", "Amp Mute")
    public static let volumeUp = IrKey("Volume up", "Amp Volume Up")
    public static let volumeDown = IrKey("Volume down", "Amp Volume Down")
    /// The remote has no key per input, only next/previous (the amp steps through its inputs).
    public static let inputNext = IrKey("Next input", "Amp Input Next")
    public static let inputPrevious = IrKey("Previous input", "Amp Input Previous")
}

/// The Hisense TV's IR keys on the bridge (VIDAA codes, docs/PROTOCOLS.md).
public enum TvIrKeys {
    public static let power = IrKey("Power", "TV Power")
    public static let mute = IrKey("Mute", "TV Mute")
    public static let source = IrKey("Source", "TV Source")
    public static let up = IrKey("Up", "TV Up")
    public static let down = IrKey("Down", "TV Down")
    public static let left = IrKey("Left", "TV Left")
    public static let right = IrKey("Right", "TV Right")
    public static let ok = IrKey("OK", "TV OK")
    public static let back = IrKey("Back", "TV Back")
    public static let volumeUp = IrKey("TV volume up", "TV Volume Up")
    public static let volumeDown = IrKey("TV volume down", "TV Volume Down")
}

/// The UGREEN HDMI switch in front of the TV (codes captured from its remote).
public enum HdmiKeys {
    public static let inputs: [IrKey] = (1...5).map { IrKey("HDMI \($0)", "HDMI \($0)") }
    public static let next = IrKey("Next HDMI input", "HDMI Next")
}

/// `POST` path that presses [key] on the bridge; the name is percent-encoded (spaces as %20).
public func irPressPath(_ key: IrKey) -> String { irButtonPath(key) + "/press" }

/// `GET` path of [key]'s state: proves the button exists (and the login works) without sending anything.
public func irButtonPath(_ key: IrKey) -> String {
    // The same set Java's URLEncoder leaves alone (letters, digits, . - * _), so both apps build the same path.
    var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    allowed.insert(charactersIn: ".-*_")
    return "/button/" + (key.bridgeName.addingPercentEncoding(withAllowedCharacters: allowed) ?? key.bridgeName)
}
