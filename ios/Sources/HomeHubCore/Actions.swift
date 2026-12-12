import Foundation

/// Actions: one key that runs several steps in order, for example "stick on, TV on, amp on" (docs/DESIGN.md,
/// "Actions"). An action lives in a custom page as a `BlockKind.action` block. The raw value is stored and shared, so
/// it never changes; a step an older app does not know is dropped on reading.
public enum StepKind: String, CaseIterable {
    /// The Android TV stick on: nothing when it already is (the app knows its power state).
    case stickOn = "stick_on"
    case stickOff = "stick_off"
    /// The TV on (the id is from when Wake-on-LAN was the only way): over the TV's own protocol when it answers
    /// (nothing when it reports it is on, power when it reports standby), else by Wake-on-LAN (docs/PROTOCOLS.md).
    case tvWake = "tv_wake"
    /// The TV off over its own protocol: power only when it reports it is on.
    case tvOff = "tv_off"
    /// The TV to one input: `Step.key` is the TV's own id of it, `Step.name` its label when the step was made.
    case tvInput = "tv_input"
    /// One of the TV's remote keys (`Step.key`, a `KEY_…` code) over its own protocol.
    case tvKey = "tv_key"
    /// One key on the IR Bridge, by its button name. The amp's power key toggles.
    case ir = "ir"
    case switchOn = "switch_on"
    case switchOff = "switch_off"
    case wait = "wait"

    public var id: String { rawValue }
}

/// One step. [key]: the bridge button name (`.ir`), the TV's input id (`.tvInput`) or key code (`.tvKey`); [output]:
/// an output key (switch steps); [seconds]: `.wait`; [name]: the input's label (`.tvInput`), only for showing.
public struct Step: Equatable, Hashable {
    public var kind: StepKind
    public var key: String
    public var output: String
    public var seconds: Int
    public var name: String
    public init(_ kind: StepKind, key: String = "", output: String = "", seconds: Int = 0, name: String = "") {
        self.kind = kind; self.key = key; self.output = output; self.seconds = seconds; self.name = name
    }
}

/// A named list of steps; [id] is made once and never changes.
public struct Action: Equatable, Hashable {
    public var id: String
    public var name: String
    public var steps: [Step]
    public init(id: String, name: String, steps: [Step] = []) { self.id = id; self.name = name; self.steps = steps }
}

/// A wait lasts 1 to 60 seconds.
public let waitSeconds = 1...60

/// The IR keys an action can press, with the name the editor shows ("toggle": the key switches on and off).
public let actionIrKeys: [(key: IrKey, title: String)] = [
    (AmpKeys.power, "Amp power (toggle)"),
    (AmpKeys.inputNext, "Amp next input"),
    (AmpKeys.inputPrevious, "Amp previous input"),
    (AmpKeys.mute, "Amp mute"),
] + HdmiKeys.inputs.map { ($0, $0.label) } + [(HdmiKeys.next, "HDMI next input")]

/// The TV keys an action can press over the TV's own protocol, with the name the editor shows.
public let actionTvKeys: [(key: VidaaKey, title: String)] = [
    (.mute, "TV mute (toggle)"),
    (.input, "TV input menu"),
    (.home, "TV home"),
]

/// The bridge key of an IR step (a key this app does not list still gets sent: the bridge may know it).
public func irKeyOf(_ step: Step) -> IrKey {
    actionIrKeys.first { $0.key.bridgeName == step.key }?.key ?? IrKey(step.key, step.key)
}

/// What a step does, in a few words; [outputName] names a switch output by its key (nil: no longer there).
public func stepTitle(_ step: Step, _ outputName: (String) -> String?) -> String {
    switch step.kind {
    case .stickOn: return "Android TV on"
    case .stickOff: return "Android TV off"
    case .tvWake: return "TV on"
    case .tvOff: return "TV off"
    case .tvInput: return "TV input " + (step.name.isEmpty ? step.key : step.name)
    case .tvKey: return actionTvKeys.first { $0.key.code == step.key }?.title ?? "TV key \(step.key)"
    case .ir: return actionIrKeys.first { $0.key.bridgeName == step.key }?.title ?? step.key
    case .switchOn: return (outputName(step.output) ?? "Removed switch") + " on"
    case .switchOff: return (outputName(step.output) ?? "Removed switch") + " off"
    case .wait: return "Wait \(step.seconds) s"
    }
}

/// How a finished action ended: the line for the page header, and whether a step failed.
public struct ActionResult: Equatable {
    public let text: String
    public let failed: Bool
    public init(text: String, failed: Bool) { self.text = text; self.failed = failed }
}

/// The pause after an IR step that went out, in ms.
public let irStepPauseMs: Int64 = 300

/// Runs [action]'s steps in order (spec/fixtures/action-run.json). [run] does one step and returns nil when it
/// worked, else why not; a `.wait` step is only a [pause]. A failed step does not stop the others. After an IR key
/// that went out it pauses 300 ms: the next key right after can get lost. [progress] gets the header line before
/// each step; [outputName] names switch outputs. On the main actor, like the app's state it reports to.
@MainActor
public func runSteps(
    _ action: Action,
    outputName: (String) -> String?,
    run: (Step) async -> String?,
    pause: (Int64) async -> Void,
    progress: (String) -> Void
) async -> ActionResult {
    var failures = [String]()
    for (i, step) in action.steps.enumerated() {
        let title = stepTitle(step, outputName)
        progress("\(action.name): \(i + 1)/\(action.steps.count) \(title)…")
        var error: String?
        if step.kind == .wait {
            await pause(Int64(step.seconds) * 1000)
        } else {
            error = await run(step)
            if error == nil && step.kind == .ir { await pause(irStepPauseMs) }
        }
        if let error { failures.append("\(title): \(error)") }
    }
    let text: String
    switch failures.count {
    case 0: text = "✓ \(action.name) sent"
    case 1: text = "✗ \(action.name): \(failures[0])"
    default: text = "✗ \(action.name): \(failures[0]) (+\(failures.count - 1) more)"
    }
    return ActionResult(text: text, failed: !failures.isEmpty)
}

/// The Hisense TV over its own protocol, for running steps; implemented by the TV page's view model.
@MainActor
public protocol TvTargets: AnyObject {
    /// Brings the TV to [on]: nil when done (also when it already was), else why not. "On" fails when the TV does
    /// not answer (deep standby, or not paired): the caller then sends Wake-on-LAN.
    func tvPower(_ on: Bool) async -> String?
    /// Switches to the input with the TV's own id, waiting for a TV that is just coming on.
    func tvInput(_ sourceId: String) async -> String?
    /// Sends the key with this code.
    func tvKey(_ code: String) async -> String?
}

/// The stick and the TV's network side, for running steps; implemented by the Android TV view model.
@MainActor
public protocol ActionTargets: AnyObject {
    /// Brings the stick to [on]; nil when done, else why not.
    func stickPower(_ on: Bool) async -> String?
    /// Sends Wake-on-LAN to the TV; false when no TV with a MAC address is set up.
    func wakeTv() -> Bool
}
