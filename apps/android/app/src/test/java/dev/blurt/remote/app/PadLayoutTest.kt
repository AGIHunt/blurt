package dev.blurt.remote.app

import dev.blurt.remote.app.pad.Frame
import dev.blurt.remote.app.pad.PadLayout
import dev.blurt.remote.core.Deck
import dev.blurt.remote.core.KeyAction
import dev.blurt.remote.core.PadPoint
import dev.blurt.remote.core.RemoteChord
import dev.blurt.remote.core.RemoteHost
import dev.blurt.remote.core.ViewPort
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The layout's promises, at the sizes Android hands out: phones both ways, tablets, a foldable folded, flat, in tabletop and as a book,
 *  and small windows. */
class PadLayoutTest {
    private fun keys(l: PadLayout): List<Frame> = l.dock + listOf(l.talk, l.arrowKey) + (if (l.landscape) listOf(l.appsKey, l.drawerButton) else emptyList())

    private fun check(l: PadLayout, w: Float, h: Float) {
        val all = keys(l) + listOf(l.list, l.strip, l.settingsButton, l.keyboardButton, l.screenButton, l.transferButton, l.findButton, l.pad) + listOfNotNull(l.pad2)
        for (r in all) {
            assertTrue("inside the window: $r in ${w}x$h", r.left >= -0.01f && r.top >= -0.01f && r.right <= w + 0.01f && r.bottom <= h + 0.01f)
            assertFalse("not empty: $r", r.isEmpty)
        }
        // no two keys on top of each other, and none over a pad
        val k = keys(l)
        for (i in k.indices) for (j in i + 1 until k.size) assertFalse("keys $i and $j overlap: ${k[i]} ${k[j]}", k[i].intersects(k[j]))
        for (r in k + listOf(l.list)) {
            assertFalse("a key over the stage: $r", r.intersects(l.pad))
            l.pad2?.let { assertFalse("a key over the second pad: $r", r.intersects(it)) }
        }
        assertTrue("keys a thumb can hit", l.keyH >= 34f)
    }

    @Test fun phonePortraitIsTheIPhones() {
        val l = PadLayout(412f, 915f, 0f, 40f, 0f, 24f, lefty = false, drawerOpen = true)
        assertEquals(PadLayout.Mode.PORTRAIT, l.mode)
        check(l, 412f, 915f)
        assertEquals(44f, l.keyH)
        assertEquals("a keyboard, not a wall of keys", 357f, l.drawer.height, 0.01f)
        assertTrue(l.talk.left > l.dock.last().right)
        assertTrue(l.pad.height > 450)
    }

    // MARK: the upright phone's dock: two rows, the widths with the keys (docs/design/remote.md §Layout; iOS UprightDockTests)

    private val phones = listOf(320f to 568f, 360f to 640f, 360f to 800f, 375f to 667f, 393f to 852f, 402f to 874f, 412f to 915f, 440f to 956f)

    private fun upright(w: Float, h: Float, lefty: Boolean = false, showing: Boolean = false, keys: List<PadLayout.DockKey> = PadLayout.dockKeys(Deck.standard().dock), board: Boolean = false) =
        PadLayout(w, h, 0f, if (h > 700) 40f else 24f, 0f, if (h > 700) 24f else 0f, lefty, drawerOpen = true, withBoard = board, showing = showing, dockKeys = keys)

    private fun eachPhone(keys: List<PadLayout.DockKey> = PadLayout.dockKeys(Deck.standard().dock), check: (String, PadLayout, Boolean) -> Unit) {
        for ((w, h) in phones) for (lefty in listOf(false, true)) for (showing in listOf(false, true)) {
            val l = upright(w, h, lefty, showing, keys)
            check(l, w, h)
            check("$w×$h lefty=$lefty picture=$showing $keys", l, lefty)
        }
    }

    private fun gap(a: Frame, b: Frame) = maxOf(b.left - a.right, a.left - b.right)

    /** What holds whatever the dock has in it. (No overlaps, in view, nothing over the pad: `check`.) */
    private fun sound(at: String, l: PadLayout, least: Float = 41.9f) {
        for ((i, k) in l.dock.withIndex()) {
            assertTrue("$at: $i is ${k.width} wide", k.width >= least)
            assertEquals(at, 48f, k.height, 0.01f)
            assertTrue("$at: the talk key is the largest", l.talk.width * l.talk.height > k.width * k.height)
        }
        for (k in l.dock + l.talk) {
            assertTrue("$at: in the block $k", k.left >= l.drawer.left - 0.01f && k.right <= l.drawer.right + 0.01f && k.bottom <= l.drawer.bottom + 0.01f)
            assertTrue("$at: clear of the pages", k.top - l.list.bottom >= 9.9f)
            for (o in l.dock + l.talk) if (o != k && minOf(o.bottom, k.bottom) > maxOf(o.top, k.top)) assertTrue("$at: $k $o", gap(k, o) >= 4.99f)
        }
        assertEquals(at, 101f, l.talk.height, 0.01f)
    }

    @Test fun theSizesAreTheIPhones() {
        // each of the first five, esc, space, ⌫, ↩, talk, a key of the pages
        val want = mapOf(402f to listOf(54.2f, 54.2f, 82.9f, 59.6f, 74.2f, 90.3f, 60.2f), 375f to listOf(50.1f, 50.1f, 75.2f, 55.1f, 70.1f, 83.5f, 55.7f),
            320f to listOf(42f, 42f, 57.8f, 46.2f, 64f, 69f, 46.5f))
        for ((w, sizes) in want) {
            val l = upright(w, 800f)
            for (i in 0..4) assertEquals("$w", sizes[0], l.dock[i].width, 0.1f)
            for ((a, b) in sizes.drop(1) zip l.dock.drop(5).map { it.width } + l.talk.width + l.keyW) assertEquals("$w", a, b, 0.1f)
            assertEquals(44f, l.keyH)
        }
    }

    @Test fun theDockAsItShips() = eachPhone { at, l, lefty ->
        sound(at, l)
        for (k in l.dock) assertTrue("$at: and the widest", l.talk.width > k.width)
        val (esc, space, delete, enter) = l.dock.drop(5)
        assertEquals("$at: a slip from ⌫ sends", 10f, gap(delete, enter), 0.01f)
        for ((a, b) in listOf(enter to l.talk, esc to space, space to delete, l.dock[4] to l.talk)) assertEquals(at, 5f, gap(a, b), 0.01f)
        assertEquals("$at: esc in the outer corner", if (lefty) l.drawer.right else l.drawer.left, if (lefty) esc.right else esc.left, 0.01f)
        assertEquals("$at: talk by the thumb", if (lefty) l.drawer.left else l.drawer.right, if (lefty) l.talk.left else l.talk.right, 0.01f)
        if (l.drawer.width > 330) for (k in l.dock - space) assertTrue("$at: space the widest", space.width > k.width)
        for (top in listOf(l.arrowKey, l.settingsButton, l.strip, l.keyboardButton)) {
            assertEquals(at, 50f, top.height, 0.01f)
            assertEquals(at, 5f, l.list.top - top.bottom, 0.01f)
        }
        assertEquals(at, 4 * 44f + 3 * 5f, l.list.height, 0.01f)
    }

    /** With the picture or without, the keys are where they were. */
    @Test fun thePictureMovesNoKey() {
        for ((w, h) in phones) for (lefty in listOf(false, true)) {
            val on = upright(w, h, lefty, showing = true)
            val off = upright(w, h, lefty)
            assertEquals(listOf(off.pad, off.list, off.talk) + off.dock, listOf(on.pad, on.list, on.talk) + on.dock)
        }
    }

    @Test fun leftHandedIsItsMirror() {
        for ((w, h) in phones) {
            val r = upright(w, h)
            val l = upright(w, h, lefty = true)
            for ((a, b) in (r.dock + r.talk) zip (l.dock + l.talk)) {
                assertEquals(w - a.right, b.left, 0.01f)
                assertEquals(a.width, b.width, 0.01f)
                assertEquals(a.top, b.top, 0.01f)
            }
            // settings stays outermost, so a slide to the left on the arrow key has room
            assertTrue(l.arrowKey.left > l.settingsButton.right)
        }
    }

    private fun <T> orders(k: List<T>): List<List<T>> = if (k.size < 2) listOf(k) else k.indices.flatMap { i -> orders(k.filterIndexed { j, _ -> j != i }).map { listOf(k[i]) + it } }

    /** Every order there can be of the last four and, with them, ⇥: the keys stay where their owner put them, and the widths go with them. */
    @Test fun widthsGoWithTheKeys() {
        val kinds = PadLayout.dockKeys(Deck.standard().dock)
        for (five in orders(kinds.takeLast(5))) {
            val all = kinds.take(4) + five
            eachPhone(all) { at, l, _ ->
                // (five keys with ↩ among them, in 320 dp: the 10 dp by it takes one from each)
                sound(at, l, least = if (l.drawer.width < 330) 40.9f else 41.9f)
                assertEquals("$at: five over four", listOf(5, 4), listOf(l.dock.take(5), l.dock.drop(5)).map { r -> r.count { it.top == r[0].top } })
                val e = all.indexOf(PadLayout.DockKey.ENTER)
                val row = if (e < 5) 0..4 else 5..8
                for (i in row) if (all[i] != PadLayout.DockKey.SPACE) assertTrue("$at: ↩ is wide", l.dock[e].width >= l.dock[i].width - 0.01f)
                val near = listOf(e - 1, e + 1).filter { it in row }
                near.firstOrNull { all[it] == PadLayout.DockKey.DELETE }?.let { assertEquals(at, 10f, gap(l.dock[e], l.dock[it]), 0.01f) }
                assertEquals("$at: one side of ↩", 1, near.count { gap(l.dock[e], l.dock[it]) > 9.9f })
            }
        }
    }

    /** Keys that are none of these, and a dock without ↩ or space: nothing left over, nothing too narrow. */
    @Test fun aDockOfOtherKeys() {
        val (plain, space, delete, enter) = PadLayout.DockKey.entries
        for (last in listOf(List(4) { plain }, listOf(plain, plain, delete, enter), listOf(space, plain, plain, plain), listOf(enter, plain, plain, plain))) {
            eachPhone(List(5) { plain } + last) { at, l, _ ->
                sound(at, l)
                assertEquals("$at: the row is full", 5f, gap(l.dock[8], l.talk), 0.01f)
            }
        }
    }

    /** A window cut short (split screen): the keys give up a little, then the dock is one row again; never the pad. */
    @Test fun aShortWindowGivesUpTheSecondRowLast() {
        var rows = 2
        for (h in 900 downTo 300 step 5) for (lefty in listOf(false, true)) {
            val l = PadLayout(400f, h.toFloat(), 0f, 0f, 0f, 0f, lefty, drawerOpen = true)
            check(l, 400f, h.toFloat())
            val now = l.dock.map { it.top }.distinct().size
            assertTrue("$h: not back and forth", now <= rows)
            rows = now
            if (h >= 505) assertEquals("$h", listOf(2f, 44f), listOf(now.toFloat(), l.keyH))
            if (now == 2) assertTrue("$h: pad ${l.pad.height}, keys ${l.keyH}", l.pad.height >= 117.9f && l.keyH >= 36f && l.dock[0].height >= 39f)
            for (k in l.dock) assertTrue("$h", l.talk.width > k.width)
        }
        assertEquals(1, rows)
    }

    /** What slides from the screen's side isn't taken for the system's back: ⌘Tab and ⌃Tab on the pages, and the arrow key by the edge. */
    @Test fun theKeysThatSlideKeepTheEdges() = eachPhone { at, l, lefty ->
        assertEquals(at, 2, l.exclusions.size)
        val tabs = l.list.top + l.keyH + PadLayout.GAP
        for (r in l.exclusions) assertTrue("$at: $r", r.height <= 200.01f && r.top <= tabs && r.bottom >= tabs + l.keyH)
        if (!lefty) assertTrue(at, l.exclusions.any { it.intersects(l.arrowKey) && it.top <= l.arrowKey.top && it.bottom >= l.arrowKey.bottom })
    }

    /** Under the computer keyboard only the gap under the arrow key is new: the dock is one row, as it was. */
    @Test fun theComputerKeyboardKeepsOneRow() {
        for ((w, h) in phones) for (lefty in listOf(false, true)) {
            val l = upright(w, h, lefty, board = true)
            assertEquals(1, l.dock.map { it.top }.distinct().size)
            assertEquals(5f, l.list.top - l.arrowKey.bottom, 0.01f)
            assertEquals(6f, l.talk.top - l.list.bottom, 0.01f)
            if (w == 402f) assertEquals(72f, l.talk.width, 1f)
        }
    }

    /** The Transfer button (2026-11-26) costs the tabs 16 to 20 dp, not a whole button: on a phone they keep room for four names. */
    @Test fun theTransferButtonLeavesTheTabsTheirRoom() {
        for ((w, strip) in listOf(360f to 114f, 412f to 146f)) {
            val l = PadLayout(w, 800f, 0f, 30f, 0f, 20f, lefty = false, drawerOpen = true)
            check(l, w, 800f)
            assertTrue("${w}: the tabs ${l.strip.width} wide", l.strip.width >= strip - 0.5f)
            assertEquals("next to the screen button", l.screenButton.left, l.transferButton.right, 0.01f)
            assertTrue("${w}: settings keeps its width", l.settingsButton.width >= 32f)
        }
    }

    /** Upright the talk key is the widest key there is: 90 dp at 402, 72 under the computer keyboard, never narrower than a key of the pages
     *  (2026-12-10, docs/design/remote.md §Layout). */
    @Test fun theTalkKeyIsNeverNarrowerThanAGridKey() {
        for (w in 320..440) for (lefty in listOf(false, true)) for (board in listOf(false, true)) {
            val at = "$w dp, lefty=$lefty, board=$board"
            val l = PadLayout(w.toFloat(), 915f, 0f, 40f, 0f, 24f, lefty = lefty, drawerOpen = true, withBoard = board)
            check(l, w.toFloat(), 915f)
            val grid = PadLayout(w.toFloat(), 915f, 0f, 40f, 0f, 24f, lefty = lefty, drawerOpen = true).keyW
            assertTrue("$at: talk ${l.talk.width}, a grid key $grid", l.talk.width >= grid - 0.01f)
            assertTrue("$at: dock ${l.dock[0].width}", l.dock[0].width >= if (board) 22f else 41.9f)
            assertEquals(at, if (lefty) l.drawer.left else l.drawer.right, if (lefty) l.talk.left else l.talk.right, 0.5f)
            if (w == 402) assertEquals(at, if (board) 72f else 90.3f, l.talk.width, 1f)
        }
    }

    /** Sideways too it's no smaller than a key of the pages, in area: the column is wider for it. */
    @Test fun theTalkKeyIsTheBiggestSidewaysToo() {
        for ((w, h) in listOf(640f to 360f, 780f to 360f, 891f to 411f, 915f to 412f, 960f to 440f)) for (lefty in listOf(false, true)) {
            val l = PadLayout(w, h, 40f, 0f, 0f, 0f, lefty = lefty, drawerOpen = true)
            check(l, w, h)
            assertTrue("$w: ${l.talk.width}", l.talk.width in 56f..68f)
            assertTrue("$w: talk ${l.talk.width}×${l.talk.height}, a key ${l.keyW}×${l.keyH}",
                l.talk.width >= 67.9f || l.talk.width * l.talk.height >= l.keyW * l.keyH - 0.5f)
        }
    }

    /** The edit card's button is never bigger than the talk key, at any size (the founder, 2026-12-10), and on a big screen too the talk key is
     *  at least as wide as a key of the pages. */
    @Test fun theEditButtonIsNeverBiggerThanTheTalkKey() {
        val book = PadLayout.Fold(Frame(420f, 0f, 421f, 841f), vertical = true, halfOpened = true)
        val table = PadLayout.Fold(Frame(0f, 420f, 841f, 421f), vertical = false, halfOpened = true)
        val sizes = (320..440).map { Triple(it.toFloat(), 915f, null) } + listOf(640f to 360f, 780f to 360f, 915f to 412f, 960f to 440f, 600f to 960f,
            800f to 1280f, 1280f to 800f, 1024f to 768f, 412f to 400f, 600f to 300f).map { Triple(it.first, it.second, null) } + listOf(Triple(841f, 841f, book), Triple(841f, 841f, table))
        for ((w, h, f) in sizes) for (lefty in listOf(false, true)) for (board in listOf(false, true)) {
            val l = PadLayout(w, h, 0f, 0f, 0f, 0f, lefty, drawerOpen = true, fold = f, withBoard = board)
            val at = "${w}x$h lefty=$lefty board=$board: talk ${l.talk.width}×${l.talk.height}"
            val b = PadLayout.editButton(l.talk)
            assertTrue("$at, the button ${b.width}×${b.height}", b.width <= l.talk.width + 0.01f && b.height <= l.talk.height + 0.01f)
            // (with a big screen's computer keyboard out there are no pages: the talk key is one of its top row)
            if (!l.landscape && l.board?.quick.isNullOrEmpty()) assertTrue("$at, a key ${l.keyW}", l.talk.width >= l.keyW - 0.01f)
            if (w == 402f) { assertEquals(at, 72f, b.width, 0.5f); assertEquals(at, 44f, b.height) }
        }
        // in full screen the talk key is 64 × 56; with none in sight the button is a phone's
        assertEquals(Frame(0f, 0f, 64f, 44f), PadLayout.editButton(Frame(800f, 300f, 864f, 356f)))
        assertEquals(Frame(0f, 0f, 72f, 44f), PadLayout.editButton(Frame()))
    }

    /** Upright the computer's picture is in the middle of the stage, not at its bottom under one big black band (docs/design/remote.md §Layout),
     *  and a finger on it is where it looks to be. */
    @Test fun thePictureIsInTheMiddleUpright() {
        for ((w, h) in listOf(320f to 640f, 360f to 808f, 412f to 915f)) for (lefty in listOf(false, true)) for (board in listOf(false, true)) {
            val l = PadLayout(w, h, 0f, 24f, 0f, 24f, lefty = lefty, drawerOpen = false, withBoard = board, showing = true)
            check(l, w, h)
            val off = PadLayout(w, h, 0f, 24f, 0f, 24f, lefty = lefty, drawerOpen = true, withBoard = board)
            assertEquals("the stage and the keys are where they were without it", listOf(off.pad, off.talk, off.list), listOf(l.pad, l.talk, l.list))
            val port = ViewPort().apply { reshape(l.pad.width.toDouble() / l.pad.height / 1.6, l.alignY.toDouble()) }
            val v = port.rect
            val top = -v.minY / v.height * l.pad.height
            val bottom = l.pad.height - (1 - v.minY) / v.height * l.pad.height
            assertEquals("$w×$h, board=$board: as much over it as under it", top, bottom, 0.5)
            if (!board) assertTrue("$w×$h: room under it, $bottom", bottom > if (w < 360) 25 else 40)
            // the stage's middle is the picture's, and the middle of the scroll edge's mark
            assertEquals(0.5, v.midY, 0.001)
            // a pinch keeps what's between the fingers there, and let go of at the whole screen the picture is in the middle again
            fun under(x: Double, y: Double) = port.rect.let { PadPoint(it.minX + x * it.width, it.minY + y * it.height) }
            val at = under(0.3, 0.6)
            port.change(6.0, PadPoint(0.0, 0.0), PadPoint(0.3, 0.6))
            assertEquals(at.x, under(0.3, 0.6).x, 0.001)
            assertEquals(at.y, under(0.3, 0.6).y, 0.001)
            port.change(0.1, PadPoint(0.0, 0.0), PadPoint(0.3, 0.6))
            port.settle()
            assertEquals(v, port.rect)
            assertEquals(l.pad.height / 2, PadLayout.edgeMark(l.pad.width, l.pad.height, lefty).let { (it.top + it.bottom) / 2 }, 0.01f)
        }
        // a big screen's stays by the keys
        assertEquals(1f, PadLayout(800f, 1280f, 0f, 24f, 0f, 24f, lefty = false, drawerOpen = false, showing = true).alignY)
    }

    @Test fun phoneLandscapeHasTheThumbColumn() {
        val l = PadLayout(915f, 412f, 40f, 0f, 0f, 0f, lefty = false, drawerOpen = true)
        assertEquals(PadLayout.Mode.LANDSCAPE, l.mode)
        check(l, 915f, 412f)
        // the cutout's end has the rarely needed, the thumb's end the talk key
        assertTrue(l.settingsButton.left < 100 && l.talk.left > 800)
        // keys key-shaped: no taller than 1.25 times their width
        assertTrue(l.keyH <= l.keyW * 1.25f + 0.5f)
        val away = PadLayout(915f, 412f, 40f, 0f, 0f, 0f, lefty = false, drawerOpen = false)
        assertTrue("put away, the picture gets the room", away.pad.width > l.pad.width + 300)
    }

    @Test fun tabletGetsAStageAndAPhoneSizedPanel() {
        val l = PadLayout(1280f, 800f, 0f, 0f, 0f, 0f, lefty = false, drawerOpen = true)
        assertEquals(PadLayout.Mode.SPLIT, l.mode)
        check(l, 1280f, 800f)
        assertTrue("never stretched keys", l.drawer.width <= PadLayout.PANEL_W)
        assertEquals(48f, l.keyH)
        assertTrue(l.pad.width > 800 && l.pad2 != null)
    }

    @Test fun tabletPortraitStacks() {
        val l = PadLayout(800f, 1280f, 0f, 0f, 0f, 0f, lefty = false, drawerOpen = true)
        assertEquals(PadLayout.Mode.STACK, l.mode)
        check(l, 800f, 1280f)
        assertTrue(l.drawer.width <= PadLayout.PANEL_W)
        assertTrue(l.pad.bottom <= l.drawer.top)
    }

    @Test fun nothingCrossesTheFold() {
        // book: the fold down the middle
        val book = PadLayout.Fold(Frame(420f, 0f, 421f, 841f), vertical = true, halfOpened = true)
        val b = PadLayout(841f, 841f, 0f, 0f, 0f, 0f, lefty = false, drawerOpen = true, fold = book)
        check(b, 841f, 841f)
        for (r in keys(b) + listOf(b.list, b.pad) + listOfNotNull(b.pad2)) assertFalse("across the fold: $r", r.intersects(book.bounds))
        // tabletop: the fold across, the picture above it
        val table = PadLayout.Fold(Frame(0f, 420f, 841f, 421f), vertical = false, halfOpened = true)
        val t = PadLayout(841f, 841f, 0f, 0f, 0f, 0f, lefty = false, drawerOpen = true, fold = table)
        assertEquals(PadLayout.Mode.STACK, t.mode)
        check(t, 841f, 841f)
        assertTrue("the picture on the upper half", t.pad.bottom <= 420f)
        for (r in keys(t) + listOf(t.list) + listOfNotNull(t.pad2)) {
            assertFalse("across the fold: $r", r.intersects(table.bounds))
            assertTrue("keys and pad on the lower half: $r", r.top >= 421f)
        }
    }

    @Test fun aFlatFoldStillDecides() {
        // a fold that separates the screen while flat (or read as flat) lays out as it does half open
        val across = PadLayout.Fold(Frame(0f, 336.4f, 841f, 336.8f), vertical = false, halfOpened = false)
        val t = PadLayout(841f, 673f, 0f, 0f, 0f, 0f, lefty = false, drawerOpen = true, fold = across)
        assertEquals(PadLayout.Mode.STACK, t.mode)
        check(t, 841f, 673f)
        for (r in keys(t) + listOf(t.list)) assertTrue("below the fold: $r", r.top >= 336.8f)
        val down = PadLayout.Fold(Frame(336.4f, 0f, 336.8f, 841f), vertical = true, halfOpened = false)
        val b = PadLayout(673f, 841f, 0f, 0f, 0f, 0f, lefty = false, drawerOpen = true, fold = down)
        assertEquals(PadLayout.Mode.SPLIT, b.mode)
        check(b, 673f, 841f)
    }

    @Test fun smallWindowsStillFit() {
        for ((w, h) in listOf(412f to 400f, 360f to 640f, 500f to 300f, 600f to 500f, 320f to 560f)) check(PadLayout(w, h, 0f, 0f, 0f, 0f, false, true), w, h)
    }

    @Test fun edgeStripsStayInTheBudget() {
        for (l in listOf(PadLayout(412f, 915f, 0f, 0f, 0f, 0f, false, true), PadLayout(915f, 412f, 0f, 0f, 0f, 0f, false, true))) {
            for (r in l.exclusions) assertTrue("200 dp a side at most", r.height <= 200.01f)
        }
    }

    @Test fun theThumbColumnHoldsEscDeleteAndReturnByWhatTheyDo() {
        for (h in RemoteHost.entries) {
            val dock = Deck.standard(h).dock
            fun at(key: String) = dock.indexOfFirst { it.action == KeyAction.Chord(RemoteChord(0, key)) }
            val t = PadLayout.thumbs(dock)
            assertEquals(PadLayout.Thumbs(at("Escape"), at("Delete"), at("Return")), t)
            val l = PadLayout(915f, 412f, 40f, 0f, 0f, 0f, lefty = false, drawerOpen = true, thumbs = t)
            check(l, 915f, 412f)
            val esc = l.dock[t.esc]
            val del = l.dock[t.delete]
            val ret = l.dock[t.enter]
            // top to bottom: toggle, apps, esc, the arrow key, delete, return, talk, all in one column
            assertEquals(listOf(l.drawerButton, l.appsKey, esc, l.arrowKey, del, ret, l.talk).map { it.top }.sorted(),
                listOf(l.drawerButton, l.appsKey, esc, l.arrowKey, del, ret, l.talk).map { it.top })
            for (r in listOf(esc, del, ret)) assertEquals(l.talk.left, r.left)
            // the other six in the drawer's row, in dock order
            val row = (0 until Deck.DOCK_COUNT).filter { !t.has(it) }
            assertEquals(6, row.size)
            assertEquals(row.map { l.dock[it].left }.sorted(), row.map { l.dock[it].left })
            assertTrue(row.all { l.dock[it].top == l.dock[row[0]].top && !l.staysOut(it) })
        }
        // moved in the dock: found where they went
        val d = Deck.standard().dock
        val moved = listOf(d[8], d[7], d[6]) + d.subList(0, 6)
        assertEquals(PadLayout.Thumbs(8, 1, 0), PadLayout.thumbs(moved))
        // one swapped out of the dock: its place as shipped stands in, unless another of the three is there
        val noEsc = d.toMutableList().also { it[5] = Deck.standard().sections[0].slots[0] }
        assertEquals(PadLayout.Thumbs(5, 7, 8), PadLayout.thumbs(noEsc))
        assertEquals("with space before it, as on a tablet", PadLayout.Thumbs(6, 7, 8), PadLayout.thumbs(noEsc.toMutableList().also { it[5] = noEsc[6]; it[6] = noEsc[5] }))
        val crowded = listOf(d[7]) + d.subList(0, 5) + listOf(d[8], d[6], Deck.standard().sections[0].slots[0])
        assertEquals("esc's place has return: the last free one", PadLayout.Thumbs(8, 0, 6), PadLayout.thumbs(crowded))
    }

    /** The computer keyboard at every size: in view, over nothing, its keys big enough, and a trackpad left. */
    @Test fun theComputerKeyboardFitsEverywhere() {
        val fold = PadLayout.Fold(Frame(0f, 440f, 800f, 440f), vertical = false, halfOpened = true)
        val book = PadLayout.Fold(Frame(420f, 0f, 420f, 800f), vertical = true, halfOpened = true)
        for ((w, h, f) in listOf(Triple(412f, 915f, null), Triple(360f, 780f, null), Triple(360f, 640f, null), Triple(915f, 412f, null), Triple(780f, 360f, null),
            Triple(1280f, 800f, null), Triple(800f, 1280f, null), Triple(600f, 960f, null), Triple(840f, 800f, null), Triple(800f, 880f, fold), Triple(840f, 800f, book))) {
            for (lefty in listOf(false, true)) for (displays in listOf(false, true)) {
                val l = PadLayout(w, h, if (w > h && h < 480) 40f else 0f, if (w < h) 30f else 0f, 0f, 0f, lefty, drawerOpen = true, fold = f, displays = displays, withBoard = true)
                val b = l.board!!
                val big = b.quick.isNotEmpty()
                val all = mutableListOf("pad" to l.pad, "board" to b.frame, "settings" to l.settingsButton, "find" to l.findButton, "screen" to l.screenButton, "transfer" to l.transferButton, "keyboard" to l.keyboardButton)
                l.pad2?.let { all += "pad2" to it }
                if (displays) all += "display" to l.displayButton
                b.quick.forEachIndexed { i, q -> all += "quick$i" to q }
                if (!l.landscape) all += "switch" to l.strip
                if (!big) {
                    all += "talk" to l.talk
                    all += "arrow" to l.arrowKey
                    l.dock.forEachIndexed { i, d -> if (!l.landscape || l.staysOut(i)) all += "dock$i" to d }
                }
                val at = "${w}x$h lefty=$lefty displays=$displays"
                for ((n, r) in all) {
                    assertTrue("$at: $n $r in view", r.left >= -0.01f && r.top >= -0.01f && r.right <= w + 0.01f && r.bottom <= h + 0.01f)
                    assertFalse("$at: $n $r empty", r.isEmpty)
                }
                for (i in all.indices) for (j in i + 1 until all.size) {
                    val x = all[i].second
                    val y = all[j].second
                    val over = minOf(x.right, y.right) - maxOf(x.left, y.left) > 0.5f && minOf(x.bottom, y.bottom) - maxOf(x.top, y.top) > 0.5f
                    assertFalse("$at: ${all[i]} overlaps ${all[j]}", over)
                }
                val unit = dev.blurt.remote.core.FullTier.unit(b.frame.width, b.tier)
                assertTrue("$at: keys $unit wide", unit >= if (w < 380) 28f else 31f)
                assertTrue("$at: keys ${b.heights} tall", b.heights.drop(1).min() >= 32f)
                assertTrue("$at: the stage ${l.pad}", l.pad.height >= 100f)
                if (big) assertTrue("$at: one trackpad or the other", b.bandsArePad != (l.pad2 != null))
            }
        }
    }
}
