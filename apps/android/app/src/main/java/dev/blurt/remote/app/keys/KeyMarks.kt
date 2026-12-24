// Icons no symbol set has, drawn here as on the iPhone (Keys/KeyMarks.swift). Each is what the key looks like on the computer: ⌘Tab's row of
// apps with one picked out, a tab bar with the tab you'd land on filled in, selected text with a phone's handles,
// lines of text with a pencil at them (voice edit: a pencil alone is drawing, or renaming). Line weights match the
// Material Symbols around them.
package dev.blurt.remote.app.keys

import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF

object KeyMarks {
    val names = setOf("apps", "tabNext", "tabPrevious", "tabNew", "tabClose", "selectAll", "edit", "copyTerminal", "transfer")

    /** The mark's own size, in dp (it's drawn at `scale` dp per unit). */
    fun size(name: String): Pair<Float, Float> = when (name) {
        "apps" -> 36f to 18f
        "selectAll" -> 26f to 20f
        "edit" -> 25f to 20f
        "copyTerminal" -> 22f to 20f
        "transfer" -> 18f to 20f
        else -> 24f to 18f
    }

    /** Draws `name` centred on (cx, cy), `s` px per unit, in `color`. */
    fun draw(c: Canvas, name: String, cx: Float, cy: Float, s: Float, color: Int) {
        val (w, h) = size(name)
        c.save()
        c.translate(cx - w * s / 2, cy - h * s / 2)
        c.scale(s, s)
        val p = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
        when (name) {
            "apps" -> apps(c, p)
            "tabNext" -> tabs(c, p, next = true)
            "tabPrevious" -> tabs(c, p, next = false)
            "tabNew" -> { window(c, p); line(c, p, 12f, 9f, 12f, 14.4f); line(c, p, 9.3f, 11.7f, 14.7f, 11.7f) }
            "tabClose" -> { window(c, p); line(c, p, 9.9f, 9.6f, 14.1f, 13.8f); line(c, p, 14.1f, 9.6f, 9.9f, 13.8f) }
            "selectAll" -> selectAll(c, p)
            "edit" -> edit(c, p)
            "copyTerminal" -> copyTerminal(c, p)
            "transfer" -> transfer(c, p)
        }
        c.restore()
    }

    private fun line(c: Canvas, p: Paint, x0: Float, y0: Float, x1: Float, y1: Float) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.5f
        c.drawLine(x0, y0, x1, y1, p)
    }

    /** The switcher: a row of apps, one of them picked out. */
    private fun apps(c: Canvas, p: Paint) {
        p.style = Paint.Style.FILL
        for (x in floatArrayOf(0.5f, 12.5f, 22.5f, 30f)) c.drawRoundRect(RectF(x, 6f, x + 5.5f, 12f), 1.6f, 1.6f, p)
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.5f
        c.drawRoundRect(RectF(8.75f, 2.75f, 21.75f, 15.25f), 3.4f, 3.4f, p)
    }

    /** A window with a tab bar: all the keys about tabs look like one family. */
    private fun window(c: Canvas, p: Paint) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.4f
        c.drawRoundRect(RectF(1.2f, 1.2f, 22.8f, 16.8f), 3f, 3f, p)
        c.drawLine(1f, 6.5f, 23f, 6.5f, p)
    }

    private fun tabs(c: Canvas, p: Paint, next: Boolean) {
        c.save()
        val clip = Path().apply { addRoundRect(RectF(1.2f, 1.2f, 22.8f, 16.8f), 3f, 3f, Path.Direction.CW) }
        c.clipPath(clip)
        p.style = Paint.Style.FILL
        c.drawRect(if (next) 12f else 0f, 0f, if (next) 24f else 12f, 6.5f, p)
        c.restore()
        window(c, p)
        // which way, in the page under the tabs
        val x = 12f
        val y = 11.6f
        val d = if (next) 1f else -1f
        p.strokeWidth = 1.5f
        val chevron = Path().apply { moveTo(x - 1.5f * d, y - 2.6f); lineTo(x + 1.5f * d, y); lineTo(x - 1.5f * d, y + 2.6f) }
        c.drawPath(chevron, p)
    }

    private fun edit(c: Canvas, p: Paint) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.6f
        for ((y, x1) in listOf(3.5f to 18f, 8.5f to 13.5f, 13.5f to 8.5f)) c.drawLine(2f, y, x1, y, p)
        // the pencil, lying along x from its point, then turned up to the right (inside `draw`'s save)
        p.strokeWidth = 1.4f
        c.translate(11.4f, 18.4f)
        c.rotate(-45f)
        c.drawPath(Path().apply { moveTo(0f, 0f); lineTo(3.4f, -2.1f); lineTo(14f, -2.1f); lineTo(14f, 2.1f); lineTo(3.4f, 2.1f); close() }, p)
        c.drawLine(11f, -2.1f, 11f, 2.1f, p)
    }

    /** Copy in a terminal: Copy's two pages, a prompt on the one in front. */
    private fun copyTerminal(c: Canvas, p: Paint) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.5f
        // one path: the marks are translucent, and strokes drawn one by one would double where they meet
        c.drawPath(Path().apply {
            // the page behind, as much of it as shows
            moveTo(3.6f, 14f); quadTo(1.5f, 14f, 1.5f, 12f); lineTo(1.5f, 3.6f); quadTo(1.5f, 1.2f, 3.9f, 1.2f); lineTo(13.4f, 1.2f); quadTo(15.4f, 1.2f, 15.4f, 3.2f)
            addRoundRect(RectF(6f, 5.4f, 21f, 18.6f), 2.6f, 2.6f, Path.Direction.CW)
            // ›_
            moveTo(9.4f, 9.4f); lineTo(12f, 12f); lineTo(9.4f, 14.6f)
            moveTo(14f, 14.8f); lineTo(17.4f, 14.8f)
        }, p)
    }

    /** Files either way: a page with an arrow up and down on it. Two bare arrows said nothing about what goes (2026-12-25). */
    private fun transfer(c: Canvas, p: Paint) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.5f
        c.drawPath(Path().apply {
            moveTo(11f, 1.2f); lineTo(4.4f, 1.2f); quadTo(1.8f, 1.2f, 1.8f, 3.8f); lineTo(1.8f, 16.2f); quadTo(1.8f, 18.8f, 4.4f, 18.8f)
            lineTo(13.6f, 18.8f); quadTo(16.2f, 18.8f, 16.2f, 16.2f); lineTo(16.2f, 6.4f); lineTo(11f, 1.2f); lineTo(11f, 6.4f); lineTo(16.2f, 6.4f)
            moveTo(9f, 8.4f); lineTo(9f, 15.8f)
            moveTo(6.9f, 10.4f); lineTo(9f, 8.3f); lineTo(11.1f, 10.4f)
            moveTo(6.9f, 13.8f); lineTo(9f, 15.9f); lineTo(11.1f, 13.8f)
        }, p)
    }

    /** Text selected: the lines between the two handles a phone shows. */
    private fun selectAll(c: Canvas, p: Paint) {
        p.style = Paint.Style.STROKE
        p.strokeWidth = 1.6f
        for ((y, x0, x1) in listOf(Triple(5f, 7f, 21f), Triple(10f, 5f, 21f), Triple(15f, 5f, 16f))) c.drawLine(x0, y, x1, y, p)
        p.strokeWidth = 1.3f
        c.drawLine(3.2f, 4f, 3.2f, 12f, p)
        c.drawLine(22.8f, 8f, 22.8f, 16f, p)
        p.style = Paint.Style.FILL
        c.drawCircle(3.2f, 3f, 2.2f, p)
        c.drawCircle(22.8f, 17f, 2.2f, p)
    }
}
