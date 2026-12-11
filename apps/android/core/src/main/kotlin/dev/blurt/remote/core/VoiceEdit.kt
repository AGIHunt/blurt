// A voice edit as the phone knows it (docs/design/voice-edit.md §The phone): which of its two voice keys the take in hand belongs to, and what
// to say about how it went. The computer does the work, and says the same phases for an edit as for a dictation; only this phone's own
// presses tell them apart. No clock and no views in here, so all of it can be tested.
package dev.blurt.remote.core

class VoiceEdit {
    enum class Stage {
        IDLE,
        /** the key was pressed here, and the computer hasn't said it listens */
        ASKED,
        LISTENING,
        /** the words are in: the computer is recognising them, or making the change */
        WORKING,
    }

    /** What the pad says where the live words are. */
    sealed class Said {
        /** what a dictation typed, with Edit beside it */
        data class Typed(val text: String) : Said()
        /** `change`: the one change itself, “三点 → 四点”, when the computer says it */
        data class Applied(val changes: Int, val change: String? = null) : Said()
        /** the new text, not written yet: Apply or Discard */
        data class Preview(val text: String) : Said()
        data object Copied : Said()
        data object Undone : Said()
        data object Nothing : Said()
        /** `why`: as the computer says it, when it did */
        data class Failed(val why: String? = null) : Said()

        /** how long it stays, ms; 0: until it's answered */
        val stays: Long get() = when (this) {
            is Preview -> 0
            is Typed, is Applied -> 8000        // there's something to tap
            Copied, is Failed -> 6000           // a sentence to read
            Undone, Nothing -> 4000
        }
    }

    data class State(
        val stage: Stage = Stage.IDLE,
        val said: Said? = null,
        /** a dictation listens: the Edit key does nothing, as on the computer */
        val dictating: Boolean = false,
        /** the Edit button is there, after something landed: how many times it has been, so its time can start over. 0: it isn't */
        val offer: Int = 0,
    ) {
        /** an edit has the microphone: the talk key doesn't offer a second take */
        val talkWaits: Boolean get() = stage == Stage.ASKED || stage == Stage.LISTENING
    }

    var state = State()
        private set
    /** an answer is still to come for something this phone asked */
    private var waiting = false
    /** the phone ended it itself (Cancel, Discard): nothing to say about that */
    private var quiet = false
    private var applying = false
    /** Undo or Discard went: the next `edited` answers that, and says nothing about a take begun since */
    private var owed = false
    /** why this edit came to nothing, once the computer said it */
    private var why: String? = null
    private var offers = 0

    private fun ask() {
        waiting = true
        quiet = false
        why = null
        applying = false
    }

    private fun offer(): Int = ++offers

    /** The Edit key goes down. false: not now (a dictation listens, or the last edit is still being made), and nothing is sent. */
    fun press(): Boolean {
        if (state.dictating || state.stage == Stage.WORKING) return false
        // pressed again while it listens: that ends it, and the computer says the rest
        if (state.stage == Stage.IDLE) {
            ask()
            // what's said stays until it listens, so the button isn't alone for a moment in between. A rewrite goes with the press
            state = state.copy(stage = Stage.ASKED, said = state.said.takeIf { it !is Said.Preview })
        }
        return true
    }

    /** Let go of, and the computer never listened. */
    fun gaveUp() { if (state.stage == Stage.ASKED) state = state.copy(stage = Stage.IDLE) }

    fun phase(p: RemoteDictationPhase) {
        val s = state.stage
        state = when (p) {
            // a new take, whoever started it: what the last one said goes, and with a dictation the button
            RemoteDictationPhase.LISTENING -> if (s == Stage.ASKED || s == Stage.LISTENING) State(Stage.LISTENING, offer = state.offer) else {
                waiting = false
                State(dictating = true)
            }
            RemoteDictationPhase.TRANSCRIBING, RemoteDictationPhase.POLISHING -> {
                owed = false
                state.copy(stage = if (s == Stage.LISTENING || applying) Stage.WORKING else s, dictating = false)
            }
            // ASKED stays: this may be the end of the take before
            RemoteDictationPhase.IDLE, RemoteDictationPhase.UNAVAILABLE -> state.copy(stage = if (s == Stage.ASKED) s else Stage.IDLE, dictating = false)
        }
    }

    fun typed(text: String) {
        if (text.isBlank() || state.stage != Stage.IDLE) return
        state = state.copy(said = Said.Typed(text.trim()), offer = offer())
    }

    /** The computer says something. true: it's why an edit came to nothing, and is said as how every edit went is. */
    fun notice(text: String): Boolean {
        if (late) return true
        if (!waiting || state.stage == Stage.LISTENING) return false
        why = text
        state = state.copy(said = Said.Failed(text))
        return true
    }

    /** what comes now answers Undo or Discard, with another take begun already */
    private val late get() = owed && state.stage != Stage.IDLE

    fun edited(outcome: RemoteEditOutcome, changes: Int, text: String?) {
        val skip = late
        owed = false
        if (skip) return
        val say = when (outcome) {
            RemoteEditOutcome.APPLIED -> Said.Applied(maxOf(1, changes), text?.trim()?.replace(Regex("\\s+"), " ")?.ifEmpty { null })
            RemoteEditOutcome.PREVIEW -> text?.let { Said.Preview(it) }
            RemoteEditOutcome.COPIED -> Said.Copied
            RemoteEditOutcome.UNDONE -> Said.Undone
            RemoteEditOutcome.NOTHING -> Said.Nothing.takeIf { waiting && !quiet }
            RemoteEditOutcome.FAILED -> Said.Failed(why).takeIf { waiting }
        }
        waiting = false
        applying = false
        // the answer to the last one, with a dictation listening already: too late to show
        state = if (state.dictating) State(dictating = true) else State(said = say, offer = offer())
    }

    /** Cancel, on the phone. */
    fun cancelled() { if (state.stage != Stage.IDLE) quiet = true }

    /** Apply, Discard or Undo was tapped. false: there's nothing it would be about any more. */
    fun applied(): Boolean {
        if (state.said !is Said.Preview) return false
        ask()
        applying = true
        state = state.copy(stage = Stage.WORKING, said = null)
        return true
    }

    fun discarded(): Boolean {
        if (state.said !is Said.Preview) return false
        quiet = true
        owed = true
        state = state.copy(said = null, offer = offer())
        return true
    }

    fun undone(): Boolean {
        if (state.said !is Said.Applied || state.stage != Stage.IDLE) return false
        ask()
        owed = true
        state = state.copy(said = null)
        return true
    }

    /** ↩ went, or another app came to the front there: what landed is behind, and the button with it. An edit under way and a rewrite that
     *  waits for its answer stay. */
    fun movedOn() {
        if (state.stage != Stage.IDLE || state.said is Said.Preview) return
        state = state.copy(said = null, offer = 0)
    }

    /** Nothing landed for OFFERED: the button goes. `offer`: the one whose time is up. */
    fun overdue(offer: Int) { if (state.offer == offer) state = state.copy(offer = 0) }

    /** `said` has been up long enough. */
    fun seen(said: Said) { if (state.said == said) state = state.copy(said = null) }

    /** The computer's picture was touched: what was said over it has been seen, and is in the way. A rewrite still waits for its answer. */
    fun glanced() { if (state.said !is Said.Preview) state = state.copy(said = null) }

    /** The session went and is being looked for. With the key still held it starts over there. A rewrite goes: by the time
     *  the session is back the computer may have another one waiting, and Apply would write that. */
    fun lost(held: Boolean) {
        waiting = held
        applying = false
        owed = false
        state = State(if (held) Stage.ASKED else Stage.IDLE)
    }

    /** The session is over, or another computer's begins. */
    fun reset() {
        waiting = false
        applying = false
        owed = false
        state = State()
    }

    companion object {
        /** how long the button stays with nothing landing, ms. It was two minutes: in the way of who had nothing to change (3 of 4 asked) */
        const val OFFERED = 30_000L

        /** How long `said` stays, ms. With the computer's picture on, what was done is on it: Undo is all that's left to offer, and for half as long. */
        fun stays(said: Said, picture: Boolean): Long = if (picture && said is Said.Applied) 4000 else said.stays

        /** ↩ is in it, and not a new line: ⇧↩ and ⌥↩ are that in most chats and agents, ⌘↩ and ⌃↩ send */
        fun sends(m: ToMac): Boolean = when (m) {
            is ToMac.Key -> m.down != false && sends(m.chord)
            is ToMac.Run -> m.steps.any { it is RemoteStep.Key && sends(it.chord) }
            else -> false
        }

        private fun sends(c: RemoteChord) = c.key == "Return" && c.mods and (RemoteModifiers.SHIFT or RemoteModifiers.OPTION) == 0
    }
}
