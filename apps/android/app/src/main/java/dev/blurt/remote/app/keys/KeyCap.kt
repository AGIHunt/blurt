// One key, drawn (docs/design/remote.md §What a key looks like; the iPhone's is Keys/KeyCap.swift): a face, and under its lower edge the wall it
// stands on. Every key in the app is this drawing: the pages, the dock, the talk key, the computer keyboard, the keys at the sides in landscape, the
// row over the phone's keyboard, voice edit's buttons and the key editor. The wall comes out of the key's own height, so no key is larger or
// anywhere else than it was.
//
// Pressed, the face goes down onto its wall: 60 ms down, 110 back. What the computer holds down stays down: a modifier, the talk key while it
// listens. With the system's animations off nothing moves, and the face's colour, the outline or the fill says it.
//
// Colour is only ever on a key, or on what a key is doing now: mint is dictation. The rest are greys.
package dev.blurt.remote.app.keys

import android.animation.ValueAnimator
import android.graphics.Canvas
import android.graphics.Paint
import android.view.View
import android.view.animation.DecelerateInterpolator
import dev.blurt.remote.app.Theme
import dev.blurt.remote.app.dp
import dev.blurt.remote.core.KeyAction
import dev.blurt.remote.core.KeySlot
import kotlin.math.min
import kotlin.math.roundToInt

/** `pressed`: the face under a finger. A dark face goes lighter and a light one darker, so the words on it stay readable: at least 4.5 : 1 on
 *  their face, pressed too, and marks 3 : 1 (KeyCapTest). */
enum class KeyTone(face: Long, pressed: Long, wall: Long, ink: Long, small: Long) {
    /** every key */
    PLAIN(0xFF2D312F, 0xFF4A4E4C, 0xFF181A19, 0xF2FFFFFF, 0xC2FFFFFF),
    /** Return: the key that ends things, findable at a glance */
    STRONG(0xFF555A57, 0xFF656A67, 0xFF2D302F, 0xFFFFFFFF, 0xDBFFFFFF),
    /** Blurt's own on the computer: Snap, Copy Text, Translate, Cards … Not white: white was the brightest thing on the screen */
    BLURT(0xFF666E6A, 0xFF565D5A, 0xFF3A3F3D, 0xFFFFFFFF, 0xFFFFFFFF),
    /** dictation: Speak, and Edit while it listens (assets/color/tokens.json `key.mint`) */
    MINT(0xFF61DBBD, 0xFF55C1A6, 0xFF36B295, 0xFF04261E, 0xFF04261E),
    /** a modifier locked down */
    LATCHED(0xFFE0E3E1, 0xFFC5C8C6, 0xFF9CA3A0, 0xFF10201C, 0xBF10201C),
    /** on a card, which is about as light as a plain key's face */
    RAISED(0xFF474C4A, 0xFF5A5F5D, 0xFF181A19, 0xF2FFFFFF, 0xCCFFFFFF),
    /** the one answer a card is waiting for (`key.primary`, dark) */
    PRIMARY(0xFFF2F4F3, 0xFFD5D7D6, 0xFFA9B0AD, 0xFF10201C, 0xBF10201C);

    val face = face.toInt()
    val pressed = pressed.toInt()
    val wall = wall.toInt()
    val ink = ink.toInt()
    val small = small.toInt()
}

/** Return's lighter grey, and Blurt's own. Record too: the talk key is the one key with a colour at rest. */
val KeySlot.tone: KeyTone
    get() = when (val a = action) {
        is KeyAction.Blurt, KeyAction.Edit -> KeyTone.BLURT
        is KeyAction.Chord -> if (a.chord.mods == 0 && a.chord.key == "Return") KeyTone.STRONG else KeyTone.PLAIN
        else -> KeyTone.PLAIN
    }

object KeyCap {
    /** The wall under a key `h` px tall, face and wall together: 2.5 dp, less under a low one. Whole pixels, or its edge would be soft. */
    fun wall(h: Float): Float = (if (h < 30.dp) 2.dp else 2.5f.dp).roundToInt().toFloat()

    /** The key without what's written on it. `down`: how far the face has gone, 0 to 1 (KeyPress). `outline`: a modifier held for the next key
     *  only, that wide. Returns how far down the face is, px: what's written on it goes with it, in a height of `b - t - wall`. */
    fun draw(c: Canvas, l: Float, t: Float, r: Float, b: Float, tone: KeyTone, p: Paint, radius: Float = Theme.KEY_RADIUS.dp, down: Float = 0f,
             pressed: Boolean = false, outline: Float = 0f): Float {
        val w = wall(b - t)
        val dy = w * down
        val rad = min(radius, (b - t - w) / 2)
        p.shader = null
        p.style = Paint.Style.FILL
        if (down < 1f) {
            p.color = tone.wall
            c.drawRoundRect(l, t + w, r, b, rad, rad, p)
        }
        p.color = if (pressed) tone.pressed else tone.face
        c.drawRoundRect(l, t + dy, r, b - w + dy, rad, rad, p)
        if (outline > 0) {
            p.style = Paint.Style.STROKE
            p.strokeWidth = outline
            p.color = KeyTone.LATCHED.face
            val i = outline / 2
            c.drawRoundRect(l + i, t + dy + i, r - i, b - w + dy - i, rad - i, rad - i, p)
            p.style = Paint.Style.FILL
        }
        return dy
    }
}

/** A face on its way down or back. One for each key, or for each finger's key where one view draws many. */
class KeyPress(private val changed: () -> Unit) {
    constructor(v: View) : this(v::invalidate)

    var at = 0f
        private set
    private var down = false
    private var run: ValueAnimator? = null

    /** Fine to call while drawing. `still`: there at once, for a key just laid out. */
    fun set(to: Boolean, still: Boolean = false) {
        if (to == down) return
        down = to
        run?.cancel()
        // the system's animations are off: nothing moves, not even at once
        if (!ValueAnimator.areAnimatorsEnabled()) { at = 0f; return changed() }
        if (still) { at = if (to) 1f else 0f; return changed() }
        run = ValueAnimator.ofFloat(at, if (to) 1f else 0f).apply {
            duration = if (to) DOWN else BACK
            interpolator = DecelerateInterpolator()
            addUpdateListener { at = it.animatedValue as Float; changed() }
            start()
        }
    }

    private companion object {
        const val DOWN = 60L
        const val BACK = 110L
    }
}
