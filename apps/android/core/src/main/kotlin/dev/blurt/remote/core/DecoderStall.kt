package dev.blurt.remote.core

/**
 * A decoder that takes frames in and gives nothing back, without an error. One may hold a few frames as a matter of course, so it's stuck
 * only with more than `HELD` in and nothing out for `LONG`. Started over each time; one that keeps at it is left longer.
 */
class DecoderStall {
    private var held = 0
    private var since = 0.0
    private var long = LONG

    /** a frame went to the decoder */
    fun went(now: Double) {
        if (held == 0) since = now
        held += 1
    }

    /** a picture came out: whatever it holds, it works */
    fun came() {
        held = 0
        long = LONG
    }

    /** a new decoder */
    fun clear() { held = 0 }

    fun stuck(now: Double): Boolean {
        if (held <= HELD || now - since < long) return false
        long = minOf(long * 2, MOST)
        return true
    }

    private companion object {
        /** more than a decoder without low latency holds back for pictures out of order */
        const val HELD = 6
        const val LONG = 1.0
        const val MOST = 16.0
    }
}
