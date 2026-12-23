package dev.blurt.remote.core

import dev.blurt.remote.core.RemoteDictationPhase.IDLE
import dev.blurt.remote.core.RemoteDictationPhase.LISTENING
import dev.blurt.remote.core.RemoteDictationPhase.POLISHING
import dev.blurt.remote.core.RemoteDictationPhase.TRANSCRIBING
import dev.blurt.remote.core.VoiceEdit.Said
import dev.blurt.remote.core.VoiceEdit.Stage
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class VoiceEditTest {
    private val e = VoiceEdit()
    private fun phases(vararg p: RemoteDictationPhase) = p.forEach { e.phase(it) }
    /** pressed, said and worked on: the computer is about to answer */
    private fun take() { assertTrue(e.press()); phases(LISTENING, TRANSCRIBING, POLISHING, IDLE) }

    @Test fun aTapStartsAndATapEnds() {
        assertTrue(e.press())
        assertEquals(Stage.ASKED, e.state.stage)
        assertTrue(e.state.talkWaits, "no second take on the way to listening")
        e.phase(LISTENING)
        assertEquals(Stage.LISTENING, e.state.stage)
        assertFalse(e.state.dictating, "it's an edit, not a dictation")
        assertTrue(e.press(), "the tap that ends it goes across")
        assertEquals(Stage.LISTENING, e.state.stage)
        e.phase(TRANSCRIBING)
        assertEquals(Stage.WORKING, e.state.stage)
        assertFalse(e.state.talkWaits)
        assertFalse(e.press(), "the last one is still being made")
        phases(POLISHING, IDLE)
        assertEquals(Stage.IDLE, e.state.stage)
        e.edited(RemoteEditOutcome.APPLIED, 3, null)
        assertEquals(Said.Applied(3), e.state.said)
    }

    @Test fun oneChangeIsSaidItself() {
        take()
        e.edited(RemoteEditOutcome.APPLIED, 1, " 三点 →\n四点 ")
        assertEquals(Said.Applied(1, "三点 → 四点"), e.state.said, "on one line")
        take()
        e.edited(RemoteEditOutcome.APPLIED, 1, " ")
        assertEquals(Said.Applied(1), e.state.said, "the count")
        assertTrue(e.undone())
    }

    @Test fun aDictationKeepsTheMicrophone() {
        e.phase(LISTENING)
        assertTrue(e.state.dictating)
        assertFalse(e.press())
        assertEquals(Stage.IDLE, e.state.stage)
        phases(TRANSCRIBING)
        assertFalse(e.state.dictating)
        assertTrue(e.press(), "its words are in: an edit may start while they're polished")
        phases(POLISHING, IDLE)
        assertEquals(Stage.ASKED, e.state.stage, "the end of the take before says nothing about this one")
        e.phase(LISTENING)
        assertEquals(Stage.LISTENING, e.state.stage)
    }

    @Test fun nobodyListened() {
        e.press()
        e.gaveUp()
        assertEquals(Stage.IDLE, e.state.stage)
        e.phase(LISTENING)
        assertTrue(e.state.dictating)
        e.gaveUp()
        assertTrue(e.state.dictating)
    }

    @Test fun aRewriteWaitsForItsAnswer() {
        take()
        e.edited(RemoteEditOutcome.PREVIEW, 1, "One.\nTwo.")
        assertEquals(Said.Preview("One.\nTwo."), e.state.said)
        assertTrue(e.applied())
        assertNull(e.state.said)
        assertEquals(Stage.WORKING, e.state.stage)
        e.phase(POLISHING)
        assertEquals(Stage.WORKING, e.state.stage, "being written: the Edit key's, not the talk key's")
        e.phase(IDLE)
        e.edited(RemoteEditOutcome.APPLIED, 0, null)
        assertEquals(Said.Applied(1), e.state.said, "at least one")
        e.undone()
        assertNull(e.state.said)
        e.edited(RemoteEditOutcome.UNDONE, 0, null)
        assertEquals(Said.Undone, e.state.said)
    }

    @Test fun aNewTakeSendsTheRewriteAway() {
        for (start in listOf<() -> Unit>({ e.press() }, { e.phase(LISTENING) })) {
            e.reset()
            take()
            e.edited(RemoteEditOutcome.PREVIEW, 1, "New")
            start()
            assertNull(e.state.said)
        }
    }

    @Test fun aRewriteGoesWithTheSessionAndAHeldKeyDoesnt() {
        take()
        e.edited(RemoteEditOutcome.PREVIEW, 1, "New")
        e.lost(held = false)
        assertEquals(VoiceEdit.State(), e.state)
        // held while the session went: it starts over there, still an edit
        e.press(); e.phase(LISTENING)
        e.lost(held = true)
        phases(IDLE, LISTENING)
        assertEquals(Stage.LISTENING, e.state.stage)
    }

    @Test fun whatThePhoneEndedItselfIsntSaid() {
        e.press(); e.phase(LISTENING)
        e.cancelled()
        e.phase(IDLE)
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertNull(e.state.said, "Cancel")
        take()
        e.edited(RemoteEditOutcome.PREVIEW, 1, "New")
        e.discarded()
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertNull(e.state.said, "Discard")
        take()
        e.edited(RemoteEditOutcome.PREVIEW, 1, "New")
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertNull(e.state.said, "discarded on the computer")
        take()
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertEquals(Said.Nothing, e.state.said, "no change came of it")
    }

    /** Undo, or Discard, and Edit straight away: their answer comes with the next take begun. */
    @Test fun theAnswerToUndoLeavesTheNextTakeAlone() {
        take()
        e.edited(RemoteEditOutcome.APPLIED, 3, null)
        e.undone()
        assertTrue(e.press())
        e.edited(RemoteEditOutcome.UNDONE, 0, null)
        assertEquals(Stage.ASKED to null, e.state.stage to e.state.said)
        e.phase(LISTENING)
        assertEquals(Stage.LISTENING, e.state.stage, "still an edit")
        phases(TRANSCRIBING, POLISHING, IDLE)
        e.edited(RemoteEditOutcome.PREVIEW, 1, "New")
        e.discarded()
        e.press(); e.phase(LISTENING)
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertEquals(Stage.LISTENING to null, e.state.stage to e.state.said)
        phases(TRANSCRIBING, POLISHING, IDLE)
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertEquals(Said.Nothing, e.state.said, "this one is the take's own")
    }

    /** Undo that couldn't be done says why, and that isn't the next take's reason. */
    @Test fun theReasonUndoFailedIsntTheNextTakes() {
        take()
        e.edited(RemoteEditOutcome.APPLIED, 3, null)
        e.undone()
        e.press()
        assertTrue(e.notice("The text has changed."), "it's about the edit, and the next one has the place")
        e.edited(RemoteEditOutcome.FAILED, 0, null)
        phases(LISTENING, TRANSCRIBING, IDLE)
        e.edited(RemoteEditOutcome.FAILED, 0, null)
        assertEquals(Said.Failed(), e.state.said)
    }

    @Test fun aReasonIsSaidOnce() {
        take()
        assertTrue(e.notice("Couldn’t find that"))
        e.edited(RemoteEditOutcome.FAILED, 0, null)
        assertEquals(Said.Failed("Couldn’t find that"), e.state.said, "the notice's words, in the card")
        assertTrue(e.press())
        e.edited(RemoteEditOutcome.FAILED, 0, null)
        assertEquals(Said.Failed(), e.state.said, "it couldn't start, and the computer didn't say why")
        assertEquals(Stage.IDLE, e.state.stage)
    }

    @Test fun whatADictationTypedIsSaidUntilTheNextTake() {
        phases(LISTENING, TRANSCRIBING, IDLE)
        e.typed(" hello ")
        assertEquals(Said.Typed("hello"), e.state.said)
        e.seen(Said.Copied)
        assertEquals(Said.Typed("hello"), e.state.said, "another's time was up")
        e.seen(Said.Typed("hello"))
        assertNull(e.state.said)
        e.typed("  ")
        assertNull(e.state.said)
    }

    // MARK: the button that outlives the words (docs/design/voice-edit.md §Where 修改 is on the phone)

    private val offered get() = e.state.offer > 0
    private fun landed() { phases(LISTENING, TRANSCRIBING, IDLE); e.typed("hello") }

    @Test fun theButtonStaysWhenTheWordsGo() {
        assertFalse(offered)
        landed()
        assertTrue(offered)
        e.seen(Said.Typed("hello"))
        assertNull(e.state.said)
        assertTrue(offered)
        assertEquals(30_000L, VoiceEdit.OFFERED)
        e.overdue(e.state.offer - 1)
        assertTrue(offered, "another one's time")
        e.overdue(e.state.offer)
        assertFalse(offered)
    }

    @Test fun everyEditLeavesTheButtonWithItsTimeNew() {
        landed()
        for (o in RemoteEditOutcome.entries) {
            val before = e.state.offer
            take()
            assertEquals(before, e.state.offer, "there all along")
            e.edited(o, 1, "New")
            assertTrue(e.state.offer > before, "$o")
        }
        // started with the deck's own key, nothing landed before
        e.reset()
        assertFalse(offered)
        e.press(); e.phase(LISTENING)
        e.cancelled()
        e.phase(IDLE)
        e.edited(RemoteEditOutcome.NOTHING, 0, null)
        assertNull(e.state.said)
        assertTrue(offered, "after Cancel, the button alone")
    }

    @Test fun whatTakesTheButtonAway() {
        landed()
        e.movedOn()
        assertEquals(VoiceEdit.State(), e.state, "↩, or another app: the words too")
        landed()
        e.phase(LISTENING)
        assertFalse(offered, "another dictation")
        e.phase(IDLE)
        landed()
        e.lost(held = false)
        assertFalse(offered, "the session went")
    }

    @Test fun anEditUnderWayAndARewriteDontMoveOn() {
        landed()
        e.press(); e.phase(LISTENING)
        e.movedOn()
        assertEquals(Stage.LISTENING, e.state.stage)
        assertTrue(offered)
        phases(TRANSCRIBING, POLISHING, IDLE)
        e.edited(RemoteEditOutcome.PREVIEW, 1, "New")
        e.movedOn()
        assertEquals(Said.Preview("New"), e.state.said)
        assertTrue(e.discarded())
        assertTrue(offered)
        assertFalse(e.discarded(), "twice")
    }

    @Test fun theWordsStayUntilItListens() {
        landed()
        e.press()
        assertEquals(Said.Typed("hello"), e.state.said)
        e.phase(LISTENING)
        assertNull(e.state.said)
    }

    @Test fun aNoticeAboutSomethingElseIsntAnEdits() {
        assertFalse(e.notice("A new device paired"))
        landed()
        assertFalse(e.notice("A new device paired"))
        e.press(); e.phase(LISTENING)
        assertFalse(e.notice("A new device paired"), "nothing has gone wrong with it yet")
        phases(TRANSCRIBING, IDLE)
        e.edited(RemoteEditOutcome.APPLIED, 1, null)
        assertFalse(e.notice("A new device paired"))
    }

    @Test fun returnSendsAndShiftReturnIsANewLine() {
        fun key(m: Int, down: Boolean? = null) = VoiceEdit.sends(ToMac.Key(RemoteChord(m, "Return"), down))
        assertTrue(key(0))
        assertTrue(key(0, true))
        assertFalse(key(0, false), "once, on the way down")
        assertTrue(key(RemoteModifiers.COMMAND))
        assertTrue(key(RemoteModifiers.CONTROL))
        assertFalse(key(RemoteModifiers.SHIFT))
        assertFalse(key(RemoteModifiers.OPTION))
        assertFalse(VoiceEdit.sends(ToMac.Key(RemoteChord(0, "Left"))))
        assertTrue(VoiceEdit.sends(ToMac.Run(listOf(RemoteStep.Text("hi"), RemoteStep.Wait(60), RemoteStep.Key(RemoteChord(0, "Return"))))))
        assertFalse(VoiceEdit.sends(ToMac.Run(listOf(RemoteStep.Text("hi")))))
    }

    @Test fun aSentenceStaysLongerThanAWord() {
        assertEquals(listOf(8000L, 8000L), listOf(Said.Typed("hi"), Said.Applied(1)).map { it.stays })
        assertEquals(listOf(6000L, 6000L, 6000L), listOf(Said.Copied, Said.Failed(), Said.Failed("why")).map { it.stays })
        assertEquals(listOf(4000L, 4000L), listOf(Said.Undone, Said.Nothing).map { it.stays })
        assertEquals(0L, Said.Preview("hi").stays, "until it's answered")
    }

    /** Over the picture Undo is offered for half as long, and a finger on the picture ends it; what needs an answer, or the button, stays. */
    @Test fun thePictureIsSoonClearAgain() {
        assertEquals(listOf(4000L, 8000L), listOf(true, false).map { VoiceEdit.stays(Said.Applied(1), it) })
        assertEquals(6000L, VoiceEdit.stays(Said.Failed(), true))
        assertEquals(0L, VoiceEdit.stays(Said.Preview("new"), true))
        val e = VoiceEdit()
        e.edited(RemoteEditOutcome.APPLIED, 1, null)
        val offer = e.state.offer
        e.glanced()
        assertEquals(null, e.state.said)
        assertEquals(offer, e.state.offer)
        e.edited(RemoteEditOutcome.PREVIEW, 1, "new")
        e.glanced()
        assertEquals(Said.Preview("new"), e.state.said)
    }

    @Test fun anAnswerThatComesTooLateIsntShown() {
        take()
        e.phase(LISTENING)
        e.edited(RemoteEditOutcome.APPLIED, 2, null)
        assertNull(e.state.said)
        assertTrue(e.state.dictating)
    }
}
