package dev.blurt.remote.core

/**
 * Whether the local network's UDP path is still there (docs/design/remote-realtime.md §10). The picture comes on it and nowhere else on a
 * local session, while taps and keys go in the TCP stream: when it goes away, everything works but the picture. Time is passed in.
 */
class LocalPath {
    enum class Step { WAIT, ASK, REOPEN }

    private var heardAt = 0.0
    private var reopenAt = 0.0
    private var gap = FIRST
    /** nothing came for `GONE`: the stream carries the pointer until something does */
    var lost = false

    fun heard(now: Double) {
        heardAt = now
        gap = FIRST
    }

    /** Once a second. The computer sends the pointer's place twice a second while the picture is on, so it's asked only when quiet. */
    fun tick(now: Double): Step {
        val quiet = now - heardAt
        if (quiet < ASK) return Step.WAIT
        if (quiet < GONE) return Step.ASK
        if (lost && now < reopenAt) return Step.ASK
        lost = true
        reopenAt = now + gap
        gap = minOf(gap * 2, MOST)
        return Step.REOPEN
    }

    private companion object {
        const val ASK = 1.5
        /** two or three questions unanswered, on a local network */
        const val GONE = 4.0
        const val FIRST = 3.0
        const val MOST = 30.0
    }
}
