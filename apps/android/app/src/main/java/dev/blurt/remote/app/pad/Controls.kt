// The small controls around the keys: an icon button (settings, find the pointer, the screen, the keyboard, the keys' switch), the chips
// over the picture while talking, and the row above the phone's keyboard.
package dev.blurt.remote.app.pad

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.widget.LinearLayout
import dev.blurt.remote.app.Fonts
import dev.blurt.remote.app.Haptics
import dev.blurt.remote.app.Remote
import dev.blurt.remote.app.Theme
import dev.blurt.remote.app.dp
import dev.blurt.remote.app.keys.Icons
import dev.blurt.remote.app.keys.KeyCap
import dev.blurt.remote.app.keys.KeyMarks
import dev.blurt.remote.app.keys.KeyPress
import dev.blurt.remote.app.keys.KeyTone
import dev.blurt.remote.core.RemoteChord
import dev.blurt.remote.core.RemoteModifiers
import dev.blurt.remote.core.ToMac
import kotlin.math.min

/** A symbol, on a key at the sides in landscape and by itself in a row of icons. Lit while what it controls is on: the key stays down and is a step
 *  lighter, the icon has a grey patch. Not white: over a picture, white was the brightest thing on the screen (founder, 2026-11-10). */
class IconButton(c: Context, var icon: String, label: String) : View(c) {
    var slab = false
        set(v) { field = v; invalidate() }
    var lit = false
        set(v) { field = v; invalidate() }
    var tint = Theme.caption
        set(v) { field = v; invalidate() }
    /** a dot at its corner: something waits behind it */
    var dot = false
        set(v) { if (field != v) { field = v; invalidate() } }
    var onTap: (() -> Unit)? = null
    var onHold: (() -> Unit)? = null
    private var down = false
    private var heldFired = false
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val cap = KeyPress(this)
    private val hold = Runnable { if (down && onHold != null) { heldFired = true; Haptics.grab(); onHold?.invoke() } }

    init {
        contentDescription = label
        isClickable = true
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        var cy = height / 2f
        if (slab) {
            cap.set(lit || down, still = !isLaidOut)
            cy = KeyCap.draw(canvas, 0f, 0f, w, height.toFloat(), if (lit) KeyTone.STRONG else KeyTone.PLAIN, p, down = cap.at, pressed = down) +
                (height - KeyCap.wall(height.toFloat())) / 2
        } else if (lit || down) {
            // the size of a key's face, not the whole tall slot
            val pw = min(w, 40.dp) / 2
            val ph = min(height.toFloat(), 32.dp) / 2
            p.color = Theme.slabPressed
            canvas.drawRoundRect(w / 2 - pw, cy - ph, w / 2 + pw, cy + ph, 9.dp, 9.dp, p)
        }
        val ink = if (lit) Theme.mark else tint
        if (icon.startsWith("mark:")) KeyMarks.draw(canvas, icon.removePrefix("mark:"), w / 2, cy, 0.95f.dp, ink) else {
            p.color = ink
            p.typeface = Fonts.symbols(context)
            p.textSize = 21.dp
            val fm = p.fontMetrics
            canvas.drawText(Icons.char(icon), w / 2, cy - (fm.ascent + fm.descent) / 2, p)
        }
        if (dot) {
            p.color = Theme.attn
            canvas.drawCircle(w / 2 + 12.dp, cy - 10.dp, 3.5f.dp, p)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { down = true; heldFired = false; invalidate(); postDelayed(hold, 450) }
            MotionEvent.ACTION_UP -> {
                removeCallbacks(hold)
                val inside = e.x in 0f..width.toFloat() && e.y in 0f..height.toFloat()
                if (down && inside && !heldFired) performClick()
                down = false
                invalidate()
            }
            MotionEvent.ACTION_CANCEL -> { removeCallbacks(hold); down = false; invalidate() }
        }
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        onTap?.invoke()
        return true
    }

    companion object {
        /** drawn here, not a font symbol */
        const val TRANSFER = "mark:transfer"
    }
}

/** A pill: mint words on black, over the picture (white for one that isn't about listening). */
class Chip(c: Context, val text: String, private val ink: Int = Theme.mint, private val act: () -> Unit) : View(c) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private var down = false

    init {
        contentDescription = text
        isClickable = true
    }

    override fun onDraw(canvas: Canvas) {
        p.color = if (down) Color.argb(230, 40, 40, 40) else Color.argb(184, 0, 0, 0)
        canvas.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), height / 2f, height / 2f, p)
        p.color = ink
        p.typeface = Fonts.medium
        p.textSize = 13.dp
        val fm = p.fontMetrics
        canvas.drawText(text, width / 2f, height / 2f - (fm.ascent + fm.descent) / 2, p)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { down = true; invalidate() }
            MotionEvent.ACTION_UP -> { if (down) performClick(); down = false; invalidate() }
            MotionEvent.ACTION_CANCEL -> { down = false; invalidate() }
        }
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        Haptics.tick()
        act()
        return true
    }

    /** as wide as its words and a margin, dp */
    fun fitWidth(): Float {
        p.typeface = Fonts.medium
        p.textSize = 13.dp
        return p.measureText(text) / resources.displayMetrics.density + 28
    }
}

/** The row above the phone's keyboard: what a phone keyboard doesn't have. */
class ModifierRow(c: Context, private val onComputer: () -> Unit, private val onClose: () -> Unit) : LinearLayout(c) {
    private val mods = mutableListOf<Pair<Key, Int>>()

    inner class Key(val label: String, val icon: String?, val act: () -> Unit) : View(context) {
        /** held for the next key: outlined. Locked: filled, as in the dock */
        var once = false
            set(v) { field = v; invalidate() }
        var locked = false
            set(v) { field = v; invalidate() }
        private var down = false
        private val cap = KeyPress(this)
        private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }

        init {
            contentDescription = label
            isClickable = true
        }

        override fun onDraw(canvas: Canvas) {
            val h = height.toFloat()
            val tone = if (locked) KeyTone.LATCHED else KeyTone.PLAIN
            cap.set(down || once || locked, still = !isLaidOut)
            val dy = KeyCap.draw(canvas, 0f, 0f, width.toFloat(), h, tone, p, 8.dp, cap.at, down, if (once) 1.5f.dp else 0f)
            p.color = tone.ink
            if (icon != null) { p.typeface = Fonts.symbols(context); p.textSize = 20.dp } else { p.typeface = Fonts.text; p.textSize = if (label.length > 2) 14.dp else 17.dp }
            val fm = p.fontMetrics
            canvas.drawText(if (icon != null) Icons.char(icon) else label, width / 2f, dy + (h - KeyCap.wall(h)) / 2 - (fm.ascent + fm.descent) / 2, p)
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> { down = true; invalidate() }
                MotionEvent.ACTION_UP -> { if (down) performClick(); down = false; invalidate() }
                MotionEvent.ACTION_CANCEL -> { down = false; invalidate() }
            }
            return true
        }

        override fun performClick(): Boolean { super.performClick(); act(); return true }
    }

    init {
        orientation = HORIZONTAL
        setBackgroundColor(Color.rgb(18, 18, 18))
        val pad = 6.dp.toInt()
        setPadding(pad, 4.dp.toInt(), pad, 4.dp.toInt())
        rebuild()
    }

    fun rebuild() {
        removeAllViews()
        mods.clear()
        val host = Remote.link.host.value
        fun add(k: Key) {
            addView(k, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f).apply { marginStart = 3.dp.toInt(); marginEnd = 3.dp.toInt() })
        }
        add(Key(context.getString(dev.blurt.remote.app.R.string.keyboard_computer), "keyboard") { Haptics.tick(); onComputer() })
        for ((m, g) in RemoteModifiers.ordered(host)) {
            val k = Key(g, dev.blurt.remote.app.keys.Icons.modifierFaces[g]) { Remote.sticky.tap(m, SystemClock.uptimeMillis() / 1000.0); Haptics.grab() }
            mods += k to m
            add(k)
        }
        add(Key(context.getString(dev.blurt.remote.app.R.string.paste_from_phone), "content_paste") {
            Haptics.tick()
            val clip = context.getSystemService(android.content.ClipboardManager::class.java)?.primaryClip?.takeIf { it.itemCount > 0 }
            // a copied image goes as the computer's clipboard and is pasted there, on a computer that takes it (remote-files.md); text as ever
            val uri = clip?.getItemAt(0)?.uri
            val image = uri != null && (clip.description.hasMimeType("image/*") || context.contentResolver.getType(uri)?.startsWith("image/") == true)
            if (image && Remote.transfers.hostHasClipboard && Remote.link.ready) Remote.transfers.pasteImage(uri!!)
            else Remote.link.type(clip?.getItemAt(0)?.coerceToText(context)?.toString() ?: "")
        })
        add(Key("esc", null) { Remote.link.send(ToMac.Key(RemoteChord(0, "Escape"), null)); Haptics.tick() })
        add(Key("⇥", "keyboard_tab") { Remote.link.send(ToMac.Key(RemoteChord(0, "Tab"), null)); Haptics.tick() })
        add(Key("↑", "keyboard_arrow_up") { Remote.link.send(ToMac.Key(RemoteChord(0, "Up"), null)); Haptics.step() })
        add(Key("↓", "keyboard_arrow_down") { Remote.link.send(ToMac.Key(RemoteChord(0, "Down"), null)); Haptics.step() })
        add(Key(context.getString(dev.blurt.remote.app.R.string.hide_keyboard), "keyboard_hide") { onClose() })
        refresh()
    }

    fun refresh() {
        val held = Remote.sticky.held
        val locked = Remote.sticky.locked
        for ((k, m) in mods) {
            k.locked = (locked and m) == m
            k.once = (held and m) == m && !k.locked
        }
    }
}


/** Which of the computer's displays the picture is of: a screen with its number, numbered left to right as the displays are arranged.
 *  A tap steps to the next one to the right; a hold opens the map. Only there when the computer has more than one. */
class DisplayButton(c: Context) : View(c) {
    var number = 0
        set(v) { field = v; invalidate() }
    var slab = false
        set(v) { field = v; invalidate() }
    var onTap: (() -> Unit)? = null
    var onHold: (() -> Unit)? = null
    private var down = false
    private var held = false
    private val cap = KeyPress(this)
    private val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { textAlign = Paint.Align.CENTER }
    private val r = RectF()
    private val hold = Runnable { if (down) { held = true; Haptics.grab(); onHold?.invoke() } }

    init {
        isClickable = true
        contentDescription = c.getString(dev.blurt.remote.app.R.string.displays)
    }

    override fun onDraw(canvas: Canvas) {
        val cx = width / 2f
        var cy = height / 2f - 1.dp
        if (slab) {
            cap.set(down, still = !isLaidOut)
            cy = KeyCap.draw(canvas, 0f, 0f, width.toFloat(), height.toFloat(), KeyTone.PLAIN, p, down = cap.at, pressed = down) +
                (height - KeyCap.wall(height.toFloat())) / 2 - 1.dp
        } else if (down) {
            p.style = Paint.Style.FILL
            p.color = Theme.slabPressed
            r.set(0f, 0f, width.toFloat(), height.toFloat())
            canvas.drawRoundRect(r, Theme.KEY_RADIUS.dp, Theme.KEY_RADIUS.dp, p)
        }
        // the screen and its stand, the weight of the symbols beside it
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.5f.dp
        p.color = if (slab) Theme.mark else Theme.caption
        r.set(cx - 10.dp, cy - 7.5f.dp, cx + 10.dp, cy + 6.5f.dp)
        canvas.drawRoundRect(r, 2.5f.dp, 2.5f.dp, p)
        canvas.drawLine(cx - 4.dp, cy + 10.dp, cx + 4.dp, cy + 10.dp, p)
        p.style = Paint.Style.FILL
        p.typeface = Fonts.medium
        p.textSize = 10.dp
        val fm = p.fontMetrics
        canvas.drawText(if (number > 0) "$number" else "·", cx, cy - 0.5f.dp - (fm.ascent + fm.descent) / 2, p)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { down = true; held = false; invalidate(); postDelayed(hold, 450) }
            MotionEvent.ACTION_UP -> {
                removeCallbacks(hold)
                if (down && !held) performClick()
                down = false
                invalidate()
            }
            MotionEvent.ACTION_CANCEL -> { removeCallbacks(hold); down = false; invalidate() }
        }
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        Haptics.tick()
        onTap?.invoke()
        return true
    }
}
