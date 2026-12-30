// Voice edit's card, at the stage's bottom by the thumb (docs/design/voice-edit.md §Where 修改 is on the phone). A dictation landed: its
// newest words and the Edit button; the words go, the button stays where it is. While an edit listens the same button is Done, with Cancel
// at the other end; then how it went: "3 changes" with Undo, the new text of a rewrite with Apply and Discard, or a word on why nothing
// changed. The button has one place in all of them: a thumb that started an edit ends it, and starts the next, without looking.
package dev.blurt.remote.app.talk

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.drawable.GradientDrawable
import android.graphics.text.LineBreaker
import android.text.Layout
import android.text.SpannableStringBuilder
import android.text.StaticLayout
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.TouchDelegate
import android.view.View
import android.view.ViewGroup
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.ScrollView
import android.widget.TextView
import androidx.core.view.ViewCompat
import dev.blurt.remote.app.Fonts
import dev.blurt.remote.app.Haptics
import dev.blurt.remote.app.R
import dev.blurt.remote.app.Remote
import dev.blurt.remote.app.Theme
import dev.blurt.remote.app.dp
import dev.blurt.remote.app.keys.DeckText
import dev.blurt.remote.app.keys.Icons
import dev.blurt.remote.app.keys.KeyCap
import dev.blurt.remote.app.keys.KeyMarks
import dev.blurt.remote.app.keys.KeyPress
import dev.blurt.remote.app.keys.KeyTone
import dev.blurt.remote.core.NewestWords
import dev.blurt.remote.core.VoiceEdit
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

@SuppressLint("ViewConstructor")
class EditLine(c: Context) : ViewGroup(c) {
    data class Shown(val words: CharSequence, val kind: Kind)
    enum class Kind {
        /** the button, nothing else */
        ALONE,
        /** what a dictation typed, or how an edit went, beside the button */
        TYPED, LINE,
        /** … with Undo: the count of changes, or the one change itself, on one line */
        APPLIED,
        /** over the computer's picture, which shows the change: the check, Undo and the button, no wider than they are */
        DONE,
        LISTENING, WORKING,
        /** a rewrite, to read before it's written */
        PREVIEW,
    }

    private val words = TextView(c)
    /** it's done: before what was changed, as on the iPhone */
    private val check = TextView(c)
    private val title = TextView(c)
    private val rewrite = TextView(c)
    private val scroll = ScrollView(c)
    private val cancel = button(R.string.chip_cancel) { Remote.link.cancelTake() }
    private val undo = button(R.string.edit_undo) { Remote.link.editUndo() }
    private val discard = button(R.string.edit_discard) { Remote.link.editDiscard() }
    private val accept = button(R.string.edit_apply, strong = true) { Remote.link.editApply() }
    val key = EditButton(c)
    private val slab = GradientDrawable().apply {
        setColor(Theme.slab)
        cornerRadius = Theme.RADIUS.dp
        setStroke(1.dp.toInt(), Theme.edge)
    }
    private var right = true
    /** the words have a row of their own, over the buttons */
    private var stacked = false
    /** the buttons' height, px */
    private var button = 0
    var shown: Shown? = null
        private set
    /** the buttons are off the picture (EditRail): only words are here, and nothing where the picture says enough */
    private var railed = false

    init {
        visibility = GONE
        words.setTextColor(Theme.mark)
        rewrite.setTextColor(Theme.mark)
        // broken into lines as `newest` breaks them
        words.breakStrategy = LineBreaker.BREAK_STRATEGY_SIMPLE
        words.hyphenationFrequency = Layout.HYPHENATION_FREQUENCY_NONE
        for (t in listOf(words, rewrite)) { t.setLineSpacing(0f, 1.1f); t.includeFontPadding = false }
        title.apply { setTextColor(Theme.caption); typeface = Fonts.medium }
        check.apply {
            setTextColor(Theme.mint)
            typeface = Fonts.symbolsFilled(context)
            text = Icons.char("check_circle")
            setTextSize(TypedValue.COMPLEX_UNIT_DIP, 22f)
            includeFontPadding = false
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        scroll.isVerticalFadingEdgeEnabled = true
        scroll.setFadingEdgeLength(16.dp.toInt())
        scroll.addView(rewrite)
        for (v in listOf(words, check, title, scroll, cancel, undo, discard, accept, key)) addView(v)
        sizes()
    }

    private fun button(label: Int, strong: Boolean = false, act: () -> Unit): TextView = KeyText(context, if (strong) KeyTone.PRIMARY else KeyTone.RAISED).apply {
        setText(label)
        typeface = Fonts.medium
        gravity = Gravity.CENTER
        isSingleLine = true
        isClickable = true
        isFocusable = true
        accessibilityDelegate = object : AccessibilityDelegate() {
            override fun onInitializeAccessibilityNodeInfo(host: View, info: AccessibilityNodeInfo) {
                super.onInitializeAccessibilityNodeInfo(host, info)
                info.className = android.widget.Button::class.java.name
            }
        }
        setOnClickListener { Haptics.tick(); act() }
    }

    /** Reading size, with the system's font size up to one and a half times, as the status card's; the buttons' own words a little less, so
     *  two of them still leave room beside them. */
    private fun sizes() {
        val scale = resources.configuration.fontScale
        val read = min(scale, 1.5f)
        val press = min(scale, 1.3f)
        title.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 13f * read)
        words.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 15f * read)
        rewrite.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 15f * read)
        for (b in listOf(cancel, undo, accept, discard)) b.setTextSize(TypedValue.COMPLEX_UNIT_DIP, 15f * press)
        key.textSize = (15f * press).dp
    }

    override fun onConfigurationChanged(newConfig: android.content.res.Configuration) {
        super.onConfigurationChanged(newConfig)
        sizes()
    }

    fun show(s: Shown?, rail: Boolean = false) {
        key.refresh()
        if (s == shown && rail == railed) return
        val was = shown
        shown = s
        railed = rail
        visibility = if (s == null || rail && (s.kind == Kind.ALONE || s.kind == Kind.DONE)) GONE else VISIBLE
        if (s == null) return
        fun on(v: View, yes: Boolean) { v.visibility = if (yes) VISIBLE else GONE }
        val preview = s.kind == Kind.PREVIEW
        // TalkBack says how it went; live words it would say into the microphone, and the typed ones were just said by the user
        words.accessibilityLiveRegion = if (s.kind == Kind.LINE || s.kind == Kind.APPLIED) ACCESSIBILITY_LIVE_REGION_POLITE else ACCESSIBILITY_LIVE_REGION_NONE
        rewrite.accessibilityLiveRegion = if (preview) ACCESSIBILITY_LIVE_REGION_POLITE else ACCESSIBILITY_LIVE_REGION_NONE
        background = if (s.words.isEmpty()) null else slab
        on(words, !preview && s.kind != Kind.DONE && s.words.isNotEmpty())
        val oneLine = s.kind == Kind.APPLIED
        words.setSingleLine(oneLine) // whether it already is can't be asked before Android 10
        words.ellipsize = if (oneLine) TextUtils.TruncateAt.MIDDLE else null
        // at work the button has room only for the ring: what it does is said beside it, under what was said
        val working = s.kind == Kind.WORKING && s.words.toString() != context.getString(R.string.edit_working)
        title.setText(if (working) R.string.edit_working else R.string.edit_preview)
        on(title, preview || working && !rail)
        on(scroll, preview)
        on(key, !preview && !rail)
        on(cancel, s.kind == Kind.LISTENING && !rail)
        val done = s.kind == Kind.APPLIED || s.kind == Kind.DONE
        on(undo, done && !rail)
        on(check, done && !rail)
        // its words aren't shown, so they're said
        if (s.kind == Kind.DONE && s != was) announceForAccessibility(s.words)
        on(discard, preview)
        on(accept, preview)
        if (preview) {
            rewrite.text = s.words
            if (was != s) scroll.scrollTo(0, 0)
        }
        requestLayout()
    }

    /**
     * Laid out `width` px wide, with the button at the `right` or the left end; the height it takes is in measuredHeight. `most`: the room there
     * is, a longer rewrite scrolls. `free`: of that, what isn't over the computer's picture. Three lines of words if they fit in it, else as
     * many as do, or as the buttons have room for anyway. The button is `keyW` × `keyH` px whatever it says (PadLayout.editButton), the others as tall.
     * `hug`: over the picture, a line of the app's own takes no more width than it has words for.
     */
    fun fit(width: Int, right: Boolean, most: Int, free: Int, keyW: Int, keyH: Int, hug: Boolean = false) {
        val s = shown ?: return
        this.right = right
        button = keyH
        val inset = INSET.dp.toInt()
        val text = TEXT.dp.toInt()
        val exactly = { v: Int -> MeasureSpec.makeMeasureSpec(v, MeasureSpec.EXACTLY) }
        val any = MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        key.measure(exactly(keyW), exactly(button))
        for (b in listOf(cancel, undo)) {
            // no wider than the button by the thumb, unless the word is
            val word = ceil(b.paint.measureText(b.text.toString())).toInt()
            b.measure(exactly(max(word + 12.dp.toInt(), min(keyW, word + 28.dp.toInt()))), exactly(button))
        }
        val half = (width - inset * 2 - 8.dp.toInt()) / 2
        for (b in listOf(discard, accept)) b.measure(exactly(half), exactly(button))
        if (s.kind == Kind.PREVIEW) {
            title.gravity = Gravity.LEFT
            title.measure(exactly(width - text * 2), any)
            scroll.measure(exactly(width - text * 2), any)
            val rest = text + title.measuredHeight + 8.dp.toInt() + BETWEEN.dp.toInt() + button + inset
            if (rest + scroll.measuredHeight > most) scroll.measure(exactly(width - text * 2), exactly(max(1, most - rest)))
            return setMeasuredDimension(width, rest + scroll.measuredHeight)
        }
        if (s.words.isEmpty()) return setMeasuredDimension(width, button + inset * 2)
        if (railed) {
            val room = width - text * 2
            val line = words.lineHeight
            val lines = if (s.kind == Kind.LINE) Int.MAX_VALUE else (LINES downTo 1).firstOrNull { it * line + (TOP * 2).dp.toInt() <= free } ?: 1
            newest(s.words, room, lines)
            words.measure(exactly(room), any)
            // a line takes no more than it needs; words being said would move as it grew
            if (s.kind == Kind.LINE && words.lineCount == 1) words.measure(exactly(min(room, ceil(words.layout.getLineWidth(0)).toInt() + 1)), any)
            return setMeasuredDimension(words.measuredWidth + text * 2, words.measuredHeight + (TOP * 2).dp.toInt())
        }
        if (s.kind == Kind.DONE) {
            check.measure(any, any)
            return setMeasuredDimension(inset * 2 + (CHECK + APART).dp.toInt() + undo.measuredWidth + key.measuredWidth, button + inset * 2)
        }
        val beside = width - text - BETWEEN.dp.toInt() - inset - key.measuredWidth -
            if (s.kind == Kind.APPLIED) undo.measuredWidth + (APART + CHECK).dp.toInt() else 0
        if (title.visibility == VISIBLE) { // right beside the ring, for either hand
            title.gravity = if (right) Gravity.RIGHT else Gravity.LEFT
            title.measure(exactly(max(1, beside)), any)
        }
        stacked = s.kind == Kind.LISTENING || title.visibility == VISIBLE ||
            s.kind == Kind.APPLIED && StaticLayout.getDesiredWidth(s.words, words.paint) > beside      // a long change; a small window, large text
        val room = if (!stacked) beside else width - text * 2 - if (s.kind == Kind.APPLIED) CHECK.dp.toInt() else 0
        check.measure(any, any)
        val line = words.lineHeight
        fun tall(lines: Int) = if (stacked) lines * line + (TOP + 10f).dp.toInt() + button + inset else max(button, lines * line) + inset * 2
        // a line of the app's own is said whole; of somebody's words the newest
        val lines = when {
            s.kind == Kind.LINE || s.kind == Kind.APPLIED -> Int.MAX_VALUE
            else -> (LINES downTo 1).firstOrNull { tall(it) <= free } ?: if (stacked) 1 else max(1, button / line)
        }
        newest(s.words, room, lines)
        words.measure(exactly(room), any)
        val narrow = hug && s.kind == Kind.LINE && words.lineCount == 1
        val wide = if (!narrow) width else min(width, width - room + ceil(words.layout.getLineWidth(0)).toInt() + 1)
        if (narrow) words.measure(exactly(room - (width - wide)), any)
        setMeasuredDimension(wide, if (stacked) words.measuredHeight + (TOP + 10f).dp.toInt() + button + inset else max(button, words.measuredHeight) + inset * 2)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        // `fit` has measured what's in it, for the size it's then given
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, l0: Int, t0: Int, r0: Int, b0: Int) {
        val s = shown ?: return
        val w = r0 - l0
        val h = b0 - t0
        val inset = INSET.dp.toInt()
        val text = TEXT.dp.toInt()
        val gap = 8.dp.toInt()
        // x from the far end, which is the left one for a right hand
        fun at(v: View, x: Int, y: Int) {
            val x0 = if (right) x else w - x - v.measuredWidth
            v.layout(x0, y, x0 + v.measuredWidth, y + v.measuredHeight)
        }
        if (railed && s.kind != Kind.PREVIEW) return words.layout(text, TOP.dp.toInt(), text + words.measuredWidth, TOP.dp.toInt() + words.measuredHeight)
        val y = h - inset - button
        at(key, w - inset - key.measuredWidth, y)
        // beside a talk key smaller than a thumb (a small tablet's computer keyboard) the button is as small; touches count 44 dp across
        val thumb = 44.dp.toInt()
        touchDelegate = if (key.visibility != VISIBLE) null
            else TouchDelegate(Rect(key.left, key.top, key.right, key.bottom).apply { inset(min(0, (width() - thumb) / 2), min(0, (height() - thumb) / 2)) }, key)
        at(cancel, inset, y)
        at(undo, w - inset - key.measuredWidth - APART.dp.toInt() - undo.measuredWidth, y)
        at(discard, inset, y)
        at(accept, w - inset - accept.measuredWidth, y)
        if (s.kind == Kind.PREVIEW) {
            at(title, text, text)
            at(scroll, text, text + title.measuredHeight + gap)
        } else {
            if (title.visibility == VISIBLE) at(title, text, y + (button - title.measuredHeight) / 2)
            if (s.kind == Kind.DONE) return at(check, inset + ((CHECK.dp - check.measuredWidth) / 2).toInt(), (h - check.measuredHeight) / 2)
            at(words, text, if (stacked) TOP.dp.toInt() else (h - words.measuredHeight) / 2)
            if (check.visibility == VISIBLE) {
                // before the words for either hand: they're read from the left
                if (right) words.offsetLeftAndRight(CHECK.dp.toInt())
                val x = words.left - (CHECK + 2).dp.toInt()
                val top = (words.top + words.bottom - check.measuredHeight) / 2
                check.layout(x, top, x + check.measuredWidth, top + check.measuredHeight)
            }
        }
    }

    /** The newest words, as many as `most` lines take: what was said first has been read. */
    private fun newest(all: CharSequence, width: Int, most: Int) {
        fun layout(t: CharSequence) = StaticLayout.Builder.obtain(t, 0, t.length, words.paint, max(1, width)).build()
        fun from(i: Int) = SpannableStringBuilder("…").append(all.subSequence(i, all.length))
        var t = all
        val whole = layout(all)
        if (whole.lineCount > most) {
            // the lines are filled from the end back, or the last of them would be whatever was left over for it
            var cut = whole.getLineStart(whole.lineCount - most)
            while (cut > 0 && layout(from(cut - 1)).lineCount <= most) cut--
            while (cut < all.length && layout(from(cut)).lineCount > most) cut++
            t = from(NewestWords.start(all, cut))
        }
        if (t.toString() != words.text.toString()) words.text = t
    }

    /** A rewrite can be read and scrolled; on the rest only the buttons take a touch, and the pad has what's around them. */
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean = (!railed && touchDelegate?.onTouchEvent(e) == true) || shown?.kind == Kind.PREVIEW

    companion object {
        private const val LINES = 3
        /** the widest it gets, dp */
        const val MOST = 440f
        /** the buttons from the card's edge, and the words */
        const val INSET = 8f
        private const val TEXT = 14f
        private const val TOP = 12f
        /** Undo from Edit: closer, two of four feared to hit the wrong one */
        private const val APART = 16f
        /** the check mark's room before the words */
        private const val CHECK = 28f
        private const val BETWEEN = 12f

        /** null: nothing landed, or a dictation has the words' place. `live`: what's being said of the change. `picture`: the computer's is on the
         *  stage, and shows what was written: the card said it again, over it (founder, 2026-12-11). */
        fun of(c: Context, e: VoiceEdit.State, live: CharSequence, picture: Boolean): Shown? {
            if (e.dictating) return null
            if (e.stage == VoiceEdit.Stage.LISTENING) return Shown(live, Kind.LISTENING)
            if (e.stage == VoiceEdit.Stage.WORKING) return Shown(live.ifEmpty { c.getString(R.string.edit_working) }, Kind.WORKING)
            fun line(id: Int) = Shown(c.getString(id), Kind.LINE)
            return when (val s = e.said) {
                is VoiceEdit.Said.Typed -> if (picture) Shown("", Kind.ALONE) else Shown(s.text, Kind.TYPED)
                is VoiceEdit.Said.Applied -> Shown(s.change ?: c.resources.getQuantityString(R.plurals.edit_changes, s.changes, s.changes), if (picture) Kind.DONE else Kind.APPLIED)
                is VoiceEdit.Said.Preview -> Shown(s.text, Kind.PREVIEW)
                VoiceEdit.Said.Copied -> line(R.string.edit_copied)
                VoiceEdit.Said.Undone -> if (picture) Shown("", Kind.ALONE) else line(R.string.edit_undone)
                VoiceEdit.Said.Nothing -> line(R.string.edit_no_change)
                is VoiceEdit.Said.Failed -> s.why?.let { Shown(it, Kind.LINE) } ?: line(R.string.edit_failed)
                null -> if (e.offer > 0) Shown("", Kind.ALONE) else null
            }
        }
    }
}

/** A key with a word on it, a pill: the word goes down with the face. */
@SuppressLint("ViewConstructor", "AppCompatCustomView")
private class KeyText(c: Context, private val tone: KeyTone) : TextView(c) {
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private val cap = KeyPress(this)

    init { setTextColor(tone.ink) }

    override fun drawableStateChanged() { super.drawableStateChanged(); invalidate() }

    override fun onDraw(canvas: Canvas) {
        val h = height.toFloat()
        cap.set(isPressed, still = !isLaidOut)
        canvas.save()
        // a line in the middle is scrolled there: the key is drawn where the view is
        val x = scrollX.toFloat()
        val dy = KeyCap.draw(canvas, x, scrollY.toFloat(), x + width, scrollY + h, tone, p, h / 2, cap.at, isPressed)
        canvas.translate(0f, dy - KeyCap.wall(h) / 2)
        super.onDraw(canvas)
        canvas.restore()
    }
}

/** Edit, Done while it listens, and a ring while the edit is made: one button of one size, never bigger than the talk key, pressed as that
 *  is (TalkPress). */
class EditButton(c: Context) : View(c) {
    /** over the computer's picture with nothing beside it: the picture shows through a little, as through the full-screen talk key */
    var floating = false
        set(v) { if (field != v) { field = v; invalidate() } }
    var textSize = 15.dp
        set(v) { if (field != v) { field = v; invalidate() } }
    private var stage = VoiceEdit.Stage.IDLE
    private var level = 0f
    private var down = false
    private val p = Paint(Paint.ANTI_ALIAS_FLAG)
    private val cap = KeyPress(this)

    init {
        isClickable = true
        isFocusable = true
        refresh()
    }

    private fun label(s: VoiceEdit.Stage) = when (s) {
        VoiceEdit.Stage.LISTENING -> context.getString(R.string.done)
        VoiceEdit.Stage.WORKING -> context.getString(R.string.edit_working)
        else -> DeckText.tr("Edit")
    }

    fun refresh() {
        stage = Remote.link.edit.value.stage
        if (stage != VoiceEdit.Stage.LISTENING) level = 0f
        isEnabled = stage != VoiceEdit.Stage.WORKING
        contentDescription = label(stage)
        ViewCompat.setStateDescription(this, if (stage == VoiceEdit.Stage.LISTENING) context.getString(R.string.talk_listening) else null)
        invalidate()
    }

    fun level(l: Float) {
        if (stage != VoiceEdit.Stage.LISTENING) return
        level = l.coerceIn(0f, 1f)
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val whole = height.toFloat()
        val h = whole - KeyCap.wall(whole)
        val r = h / 2
        val on = stage == VoiceEdit.Stage.LISTENING
        // the picker's Edit key: Blurt's own, and mint and down while it listens, as the talk key. Darker over the picture, which shows through:
        // a white page would wash the word out
        val over = floating && !on
        val tone = if (on) KeyTone.MINT else if (floating) KeyTone.PLAIN else KeyTone.BLURT
        val saved = if (over) canvas.saveLayerAlpha(0f, 0f, w, whole, 204) else canvas.save()
        cap.set(on || down, still = !isLaidOut)
        canvas.translate(0f, KeyCap.draw(canvas, 0f, 0f, w, whole, tone, p, whole / 2, cap.at, down && !on))
        if (on) {
            canvas.save()
            canvas.clipRect(r / 2, 0f, w - r / 2, h)
            TalkPress.drawLevel(canvas, w, h, level, p)
            canvas.restore()
        }
        if (stage == VoiceEdit.Stage.WORKING) {
            TalkPress.drawBusy(this, canvas, w / 2, h / 2, p, tone.ink)
            return canvas.restoreToCount(saved)
        }
        val text = label(stage)
        p.typeface = Fonts.medium
        p.textSize = textSize
        p.textAlign = Paint.Align.LEFT
        // where both don't fit the icon goes, and a word that's still too long is set smaller: the button stays as it is.
        // Done is a word by itself: a pencil beside it would say it's still to begin
        val icon = if (on || p.measureText(text) + (ICON + 3 + 16).dp > w) 0f else (ICON + 3).dp
        if (icon == 0f) p.textSize = textSize * min(1f, (w - 12.dp) / p.measureText(text))
        val x = (w - p.measureText(text) - icon) / 2
        if (icon > 0f) KeyMarks.draw(canvas, "edit", x + (ICON / 2).dp, h / 2, 0.75f.dp, tone.ink)
        p.color = tone.ink
        val fm = p.fontMetrics
        canvas.drawText(text, x + icon, h / 2 - (fm.ascent + fm.descent) / 2, p)
        canvas.restoreToCount(saved)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> pressed()
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> letGo()
        }
        return true
    }

    override fun performClick(): Boolean {
        super.performClick()
        pressed()
        letGo()
        return true
    }

    private fun pressed() {
        // held wherever the thumb goes, as the talk key is
        parent?.requestDisallowInterceptTouchEvent(true)
        down = TalkPress.down(context, edit = true)
        invalidate()
    }

    /** It came up, or the app left the screen with it held. */
    fun letGo() {
        if (!down) return
        down = false
        invalidate()
        TalkPress.up(edit = true)
    }

    private companion object {
        const val ICON = 18f
    }
}
