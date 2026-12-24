package dev.blurt.remote.app

import dev.blurt.remote.app.keys.Icons
import dev.blurt.remote.app.keys.KeyMarks
import dev.blurt.remote.app.keys.KeyTone
import dev.blurt.remote.app.keys.tone
import dev.blurt.remote.core.Deck
import dev.blurt.remote.core.KeyAction
import dev.blurt.remote.core.RemoteChord
import dev.blurt.remote.core.RemoteHost
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/** One key's colours (keys/KeyCap.kt): words stay readable on every face. Mirrors KeyCapTests.swift. */
class KeyCapTest {
    private fun part(c: Int, shift: Int) = (c shr shift and 0xFF) / 255.0

    private fun light(c: List<Double>): Double {
        val (r, g, b) = c.map { if (it <= 0.03928) it / 12.92 else ((it + 0.055) / 1.055).pow(2.4) }
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    private fun light(c: Int) = light(listOf(16, 8, 0).map { part(c, it) })

    /** WCAG, the ink laid over the face first: most of it is a white that lets the face through */
    private fun contrast(ink: Int, face: Int): Double {
        val a = part(ink, 24)
        val x = light(listOf(16, 8, 0).map { part(ink, it) * a + part(face, it) * (1 - a) })
        val y = light(face)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    @Test fun wordsReadOnEveryFace() {
        for (t in KeyTone.entries) {
            for (face in listOf(t.face, t.pressed)) {
                assertTrue("$t: ${contrast(t.ink, face)}", contrast(t.ink, face) >= 4.5)
                assertTrue("$t, the small line: ${contrast(t.small, face)}", contrast(t.small, face) >= 4.5)
            }
            assertTrue("$t: the wall is the darker one", light(t.wall) < light(t.face))
            assertNotEquals("$t: with animations off the colour is all that says it", t.pressed, t.face)
        }
    }

    /** The talk key is the one with a colour at rest: no key on the pages is mint, and only Blurt's own are its grey. */
    @Test fun onlyBlurtsKeysAreItsGrey() {
        for (h in RemoteHost.entries) {
            val d = Deck.standard(h)
            for (s in d.dock + d.sections.flatMap { it.slots } + Deck.catalogue(h).flatMap { it.slots }) {
                val want = when (val a = s.action) {
                    is KeyAction.Blurt, KeyAction.Edit -> KeyTone.BLURT
                    is KeyAction.Chord -> if (a.chord == RemoteChord(0, "Return")) KeyTone.STRONG else KeyTone.PLAIN
                    else -> KeyTone.PLAIN
                }
                assertEquals(s.title(h), want, s.tone)
            }
        }
    }

    @Test fun theNewPicturesAreThere() {
        assertTrue("copyTerminal" in KeyMarks.names)
        assertTrue("transfer" in KeyMarks.names)
        assertNotNull(Icons.glyph("sf:pencil.line"))
    }
}
