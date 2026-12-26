// What the talk key and the Edit key have in common: whose microphone listens, whether it can be had, and the drawing that says it's
// listening. Which of the two is pressed only decides the message (Link.dictationKey, Link.editKey).
package dev.blurt.remote.app.talk

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.os.SystemClock
import android.view.View
import dev.blurt.remote.app.Haptics
import dev.blurt.remote.app.R
import dev.blurt.remote.app.Remote
import dev.blurt.remote.app.Theme
import dev.blurt.remote.app.dp
import dev.blurt.remote.core.ToMac

object TalkPress {
    /** the microphone permission isn't there yet: ask, in context */
    var onAsk: (() -> Unit)? = null

    /** The key went down. False: nothing is held (why has been said), and it needn't look pressed. */
    fun down(c: Context, edit: Boolean): Boolean {
        val mic = Remote.mic
        val link = Remote.link
        val state = link.edit.value
        if (edit && !link.canEdit.value) return false
        // the other key has the take
        if (if (edit) state.dictating || state.stage == dev.blurt.remote.core.VoiceEdit.Stage.WORKING else state.talkWaits) return false
        Haptics.grab()
        val onPhone = Remote.prefs.micOnPhone
        if (!link.ready) {
            // on its way: held until it's there, it talks from here on (Link.talkHeld). A tap does nothing but say it was felt
            if (link.comingBack && (!onPhone || mic.granted && mic.start())) press(edit)
            return true
        }
        // on the public relay voice goes as Opus or not at all: this phone's microphone can't be heard there
        if (onPhone && !link.voice.carries) {
            link.sayNoVoice()
            return false
        }
        if (onPhone) {
            if (!mic.granted) {
                // the system's question takes the touch away: the first press asks, the next one talks
                onAsk?.invoke()
                return false
            }
            if (!mic.start()) {
                link.send(ToMac.Hud(c.getString(R.string.mic_unavailable)))
                return false
            }
        }
        press(edit)
        return true
    }

    private fun press(edit: Boolean) {
        if (edit) Remote.link.editKey(true) else Remote.link.dictationKey(true)
    }

    /** It came up, or the app left the screen with it held. */
    fun up(edit: Boolean) {
        Haptics.release()
        if (edit) Remote.link.editKey(false) else Remote.link.dictationKey(false)
        if (Remote.link.ready) Remote.mic.released()
    }

    /** The level moves the fill a little, from the middle outward, so a glance says the mic hears you. */
    fun drawLevel(canvas: Canvas, w: Float, h: Float, level: Float, p: Paint) {
        if (level <= 0) return
        val lw = w * level
        p.shader = LinearGradient((w - lw) / 2, 0f, (w + lw) / 2, 0f, intArrayOf(Color.TRANSPARENT, Color.argb(115, 255, 255, 255), Color.TRANSPARENT), null, Shader.TileMode.CLAMP)
        canvas.drawRect((w - lw) / 2, 0f, (w + lw) / 2, h, p)
        p.shader = null
    }

    /** The words are in, and being worked on: a ring going round, in the icon's place. */
    fun drawBusy(v: View, canvas: Canvas, cx: Float, cy: Float, p: Paint, ink: Int) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 2.dp
        p.strokeCap = Paint.Cap.ROUND
        p.color = ink
        val a = (SystemClock.uptimeMillis() % 900) / 900f * 360f
        canvas.drawArc(cx - 8.dp, cy - 8.dp, cx + 8.dp, cy + 8.dp, a, 270f, false, p)
        p.style = Paint.Style.FILL
        v.postInvalidateOnAnimation()
    }
}
