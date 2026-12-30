package dev.blurt.remote.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class LocalPathTest {
    @Test fun quietIsAskedAndGoneIsOpenedAgain() {
        val p = LocalPath()
        p.heard(10.0)
        assertEquals(LocalPath.Step.WAIT, p.tick(11.0))
        assertEquals(LocalPath.Step.ASK, p.tick(12.0))
        assertFalse(p.lost)
        assertEquals(LocalPath.Step.REOPEN, p.tick(14.5))
        assertTrue(p.lost)
    }

    @Test fun aPathThatStaysGoneIsTriedLessAndLess() {
        val p = LocalPath()
        p.heard(0.0)
        val at = (1..200).filter { p.tick(it.toDouble()) == LocalPath.Step.REOPEN }
        assertEquals(listOf(4, 7, 13, 25, 49, 79, 109), at.take(7))
    }

    @Test fun anAnswerStartsOver() {
        val p = LocalPath()
        p.heard(0.0)
        p.tick(5.0)
        p.heard(6.0)
        p.lost = false
        assertEquals(LocalPath.Step.WAIT, p.tick(7.0))
        assertEquals(LocalPath.Step.REOPEN, p.tick(10.5))
        assertEquals(LocalPath.Step.ASK, p.tick(11.5))
    }
}
