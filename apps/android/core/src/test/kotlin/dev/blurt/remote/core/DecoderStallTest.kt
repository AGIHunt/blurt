package dev.blurt.remote.core

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class DecoderStallTest {
    @Test fun aFewHeldOnAStillScreenIsNotStuck() {
        val s = DecoderStall()
        repeat(6) { s.went(it * 0.2) }
        assertFalse(s.stuck(60.0))
    }

    @Test fun framesInAndNothingOutIs() {
        val s = DecoderStall()
        repeat(20) { s.went(it / 60.0) }
        assertFalse(s.stuck(0.5))
        assertTrue(s.stuck(1.1))
        // the next decoder is given longer, until one works
        s.clear()
        repeat(20) { s.went(2 + it / 60.0) }
        assertFalse(s.stuck(3.5))
        assertTrue(s.stuck(4.1))
        s.came()
        repeat(20) { s.went(5 + it / 60.0) }
        assertTrue(s.stuck(6.1))
    }

    @Test fun picturesComingOutIsFine() {
        val s = DecoderStall()
        for (i in 0 until 600) {
            s.went(i / 60.0)
            s.came()
            assertFalse(s.stuck(i / 60.0))
        }
    }
}
