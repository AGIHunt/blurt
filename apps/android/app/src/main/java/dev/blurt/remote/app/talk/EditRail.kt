// On the phone's side with the picture on, a voice edit's buttons are off the picture: Edit where Find Pointer is, and over it, where Settings is,
// Undo or Cancel while there's one to offer (docs/design/voice-edit.md, founder, 2026-12-11). The same on the iPhone (EditCard.swift).
package dev.blurt.remote.app.talk

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.view.View
import dev.blurt.remote.app.Fonts
import dev.blurt.remote.app.Haptics
import dev.blurt.remote.app.R
import dev.blurt.remote.app.Remote
import dev.blurt.remote.app.Theme
import dev.blurt.remote.app.dp
import dev.blurt.remote.app.keys.KeyCap
import dev.blurt.remote.app.keys.KeyPress
import dev.blurt.remote.app.keys.KeyTone
import kotlin.math.min

class EditRail(c: Context) {
    enum class Offer { CANCEL, UNDO }

    val edit = EditButton(c)
    val other = RailButton(c) {
        when (offer) {
            Offer.CANCEL -> Remote.link.cancelTake()
            Offer.UNDO -> Remote.link.editUndo()
            null -> {}
        }
    }
    var on = false
        private set
    var offer: Offer? = null
        private set

    init { edit.visibility = View.GONE; other.visibility = View.GONE }

    /** `rail`: there's a rail and a picture. `swapped`: these two places have changed hands just now. */
    fun show(s: EditLine.Shown?, rail: Boolean, swapped: (findButton: Boolean, settings: Boolean) -> Unit) {
        val now = rail && s != null && s.kind != EditLine.Kind.PREVIEW
        val o = if (!now) null else when (s?.kind) {
            // Cancel stays till the answer is here, when Undo takes its place: Settings would only flash between them
            EditLine.Kind.LISTENING, EditLine.Kind.WORKING -> Offer.CANCEL
            EditLine.Kind.DONE, EditLine.Kind.APPLIED -> Offer.UNDO
            else -> null
        }
        if (now != on || o != offer) swapped(now != on, o != offer)
        on = now
        offer = o
        edit.visibility = if (on) View.VISIBLE else View.GONE
        other.visibility = if (o != null) View.VISIBLE else View.GONE
        if (o != null) other.say(if (o == Offer.UNDO) R.string.edit_undo else R.string.chip_cancel, s?.kind != EditLine.Kind.WORKING)
        edit.refresh()
    }

    companion object {
        /** a button that has just come where another was takes no touch for so long, ms: that one was for the other */
        const val SETTLES = 500L
    }
}

/** A word in the rail, as small as it takes to fit. */
@SuppressLint("ViewConstructor")
class RailButton(c: Context, act: () -> Unit) : View(c) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Fonts.medium; textAlign = Paint.Align.CENTER }
    private val cap = KeyPress(this)
    private var text = ""

    init {
        isClickable = true
        isFocusable = true
        setOnClickListener { Haptics.tick(); act() }
    }

    fun say(id: Int, enabled: Boolean) {
        text = context.getString(id)
        contentDescription = text
        isEnabled = enabled
        invalidate()
    }

    override fun drawableStateChanged() { super.drawableStateChanged(); invalidate() }

    override fun getAccessibilityClassName(): CharSequence = android.widget.Button::class.java.name

    override fun onDraw(canvas: Canvas) {
        val h = height.toFloat()
        cap.set(isPressed, still = !isLaidOut)
        val dy = KeyCap.draw(canvas, 0f, 0f, width.toFloat(), h, KeyTone.PLAIN, p, h / 2, cap.at, isPressed)
        p.color = if (isEnabled) KeyTone.PLAIN.ink else Theme.faint
        p.textSize = 15.dp
        p.textSize = 15.dp * min(1f, (width - 8.dp) / p.measureText(text))
        val fm = p.fontMetrics
        canvas.drawText(text, width / 2f, dy + (h - KeyCap.wall(h)) / 2 - (fm.ascent + fm.descent) / 2, p)
    }
}
