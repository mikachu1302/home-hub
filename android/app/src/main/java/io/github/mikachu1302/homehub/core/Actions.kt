package io.github.mikachu1302.homehub.core

/**
 * Actions: one key that runs several steps in order, for example "stick on, TV on, amp on" (docs/DESIGN.md,
 * "Actions"). An action lives in a custom page as an [BlockKind.ACTION] block. [StepKind.id] is stored and shared, so
 * it never changes; a step an older app does not know is dropped on reading.
 */
enum class StepKind(val id: String) {
    /** The Android TV stick on: nothing when it already is (the app knows its power state). */
    STICK_ON("stick_on"),
    STICK_OFF("stick_off"),
    /**
     * The TV on (the id is from when Wake-on-LAN was the only way): over the TV's own protocol when it answers
     * (nothing when it reports it is on, power when it reports standby), else by Wake-on-LAN (docs/PROTOCOLS.md).
     */
    TV_WAKE("tv_wake"),
    /** The TV off over its own protocol: power only when it reports it is on. */
    TV_OFF("tv_off"),
    /** The TV to one input: [Step.key] is the TV's own id of it, [Step.name] its label when the step was made. */
    TV_INPUT("tv_input"),
    /** One of the TV's remote keys ([Step.key], a `KEY_…` code) over its own protocol. */
    TV_KEY("tv_key"),
    /** One key on the IR bridge, by its button name. The amp's power key toggles. */
    IR("ir"),
    SWITCH_ON("switch_on"),
    SWITCH_OFF("switch_off"),
    WAIT("wait"),
    ;

    companion object {
        fun byId(id: String): StepKind? = entries.firstOrNull { it.id == id }
    }
}

/**
 * One step. [key]: the bridge button name ([StepKind.IR]), the TV's input id ([StepKind.TV_INPUT]) or key code
 * ([StepKind.TV_KEY]); [output]: an output key (switch steps); [seconds]: [StepKind.WAIT]; [name]: the input's label
 * ([StepKind.TV_INPUT]), only for showing.
 */
data class Step(val kind: StepKind, val key: String = "", val output: String = "", val seconds: Int = 0, val name: String = "")

/** A named list of steps; [id] is made once and never changes. */
data class Action(val id: String, val name: String, val steps: List<Step> = emptyList())

/** A wait lasts 1 to 60 seconds. */
val WAIT_SECONDS = 1..60

/** The IR keys an action can press, with the name the editor shows ("toggle": the key switches on and off). */
val ACTION_IR_KEYS: List<Pair<IrKey, String>> = listOf(
    AmpKeys.power to "Amp power (toggle)",
    AmpKeys.inputNext to "Amp next input",
    AmpKeys.inputPrevious to "Amp previous input",
    AmpKeys.mute to "Amp mute",
) + HdmiKeys.inputs.map { it to it.label } + listOf(HdmiKeys.next to "HDMI next input")

/** The TV keys an action can press over the TV's own protocol, with the name the editor shows. */
val ACTION_TV_KEYS: List<Pair<VidaaKey, String>> = listOf(
    VidaaKey.MUTE to "TV mute (toggle)",
    VidaaKey.INPUT to "TV input menu",
    VidaaKey.HOME to "TV home",
)

/** The bridge key of an IR step (a key this app does not list still gets sent: the bridge may know it). */
fun irKeyOf(step: Step): IrKey = ACTION_IR_KEYS.firstOrNull { it.first.bridgeName == step.key }?.first ?: IrKey(step.key, step.key)

/** What a step does, in a few words; [outputName] names a switch output by its key (null: no longer there). */
fun stepTitle(step: Step, outputName: (String) -> String?): String = when (step.kind) {
    StepKind.STICK_ON -> "Android TV on"
    StepKind.STICK_OFF -> "Android TV off"
    StepKind.TV_WAKE -> "TV on"
    StepKind.TV_OFF -> "TV off"
    StepKind.TV_INPUT -> "TV input " + step.name.ifEmpty { step.key }
    StepKind.TV_KEY -> ACTION_TV_KEYS.firstOrNull { it.first.code == step.key }?.second ?: "TV key ${step.key}"
    StepKind.IR -> ACTION_IR_KEYS.firstOrNull { it.first.bridgeName == step.key }?.second ?: step.key
    StepKind.SWITCH_ON -> (outputName(step.output) ?: "Removed switch") + " on"
    StepKind.SWITCH_OFF -> (outputName(step.output) ?: "Removed switch") + " off"
    StepKind.WAIT -> "Wait ${step.seconds} s"
}

/** How a finished action ended: the line for the page header, and whether a step failed. */
data class ActionResult(val text: String, val failed: Boolean)

/**
 * Runs [action]'s steps in order (spec/fixtures/action-run.json). [run] does one step and returns null when it
 * worked, else why not; a [StepKind.WAIT] step is only a [pause]. A failed step does not stop the others (an amp that
 * does not answer should not keep the TV off). After an IR key that went out it pauses 300 ms: the next key right
 * after can get lost. [progress] gets the line for the header before each step; [outputName] names switch outputs.
 */
suspend fun runSteps(
    action: Action,
    outputName: (String) -> String?,
    run: suspend (Step) -> String?,
    pause: suspend (Long) -> Unit,
    progress: (String) -> Unit,
): ActionResult {
    val failures = mutableListOf<String>()
    action.steps.forEachIndexed { i, step ->
        val title = stepTitle(step, outputName)
        progress("${action.name}: ${i + 1}/${action.steps.size} $title…")
        val error = if (step.kind == StepKind.WAIT) {
            pause(step.seconds * 1_000L)
            null
        } else {
            run(step).also { if (it == null && step.kind == StepKind.IR) pause(IR_STEP_PAUSE_MS) }
        }
        if (error != null) failures += "$title: $error"
    }
    return ActionResult(
        when {
            failures.isEmpty() -> "✓ ${action.name} sent"
            failures.size == 1 -> "✗ ${action.name}: ${failures[0]}"
            else -> "✗ ${action.name}: ${failures[0]} (+${failures.size - 1} more)"
        },
        failures.isNotEmpty(),
    )
}

/** The pause after an IR step that went out. */
const val IR_STEP_PAUSE_MS = 300L

/** The Hisense TV over its own protocol, for running steps; implemented by the TV page's view model. */
interface TvTargets {
    /**
     * Brings the TV to [on]: null when done (also when it already was), else why not. "On" fails when the TV does
     * not answer (deep standby, or not paired): the caller then sends Wake-on-LAN.
     */
    suspend fun tvPower(on: Boolean): String?

    /** Switches to the input with the TV's own id [sourceId], waiting for a TV that is just coming on. */
    suspend fun tvInput(sourceId: String): String?

    /** Sends the key with [code]. */
    suspend fun tvKey(code: String): String?
}

/** The stick and the TV's network side, for running steps; implemented by the Android TV view model. */
interface ActionTargets {
    /** Brings the stick to [on]; null when done, else why not. */
    suspend fun stickPower(on: Boolean): String?

    /** Sends Wake-on-LAN to the TV; false when no TV with a MAC address is set up. */
    fun wakeTv(): Boolean
}
