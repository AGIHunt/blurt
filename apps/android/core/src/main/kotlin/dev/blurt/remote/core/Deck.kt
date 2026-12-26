// The keys (Swift: apps/ios/BlurtRemote/Model/Deck.swift; docs/design/remote.md §Keys, remote-protocol.md §Default keys per host). Pages of
// one shape with tabs, a dock that stays put below them, and the talk key beside it. A key shows an icon and the key's own name, never what
// it's for: the same shortcut does different things in different apps. The phone keeps one layout per platform, because the defaults differ
// (Ctrl+C on Windows and Linux, ⌘C on a Mac) and so do the modifiers' names. Stored as JSON in Swift's Codable shape, so a deck reads the
// same on both phones.
//
// Faces are "sf:<SF Symbol name>" for an icon, "mark:<name>" for one drawn by the app (apps, tabNext, tabPrevious, tabNew, tabClose,
// selectAll, copyTerminal, edit), or any text or emoji. The Android app maps the icon names to its own. Hints and section names are English: the app localises.
package dev.blurt.remote.core

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.util.UUID

/** How a key behaves on the phone. */
sealed class KeyAction {
    /** A tap presses it. With `cycle`, holding keeps `chord.mods` down and sliding steps through (⌘Tab, Alt+Tab, Ctrl+Tab). */
    data class Chord(val chord: RemoteChord, val cycle: Boolean = false) : KeyAction()
    /** Run on the host in one go, so the timing holds whatever the Wi-Fi does. */
    data class Sequence(val steps: List<RemoteStep>) : KeyAction()
    /** Text typed at the cursor, Return after it if asked. */
    data class Text(val text: String, val enter: Boolean) : KeyAction()
    /** The arrow pad: drag for ←↑→↓, tap then drag for the same with ⇧. */
    data object Arrows : KeyAction()
    /** Tap: for the next key or click. Double tap: until tapped again. RemoteModifiers bits. */
    data class Sticky(val mods: Int) : KeyAction()
    /** The next tab where the app in front keeps its tabs: ⌃Tab, or ⌘⇧] in a terminal (the host decides). */
    data object NextTab : KeyAction()
    data class Blurt(val command: RemoteBlurtCommand) : KeyAction()
    data class System(val move: RemoteSystemMove) : KeyAction()
    /** Voice edit (docs/design/voice-edit.md): down and up go across, like the talk key's. In the picker, on a computer that can (RemoteFeature.EDIT). */
    data object Edit : KeyAction()

    fun toJson(): JsonObject = when (this) {
        is Chord -> J.case("chord", "_0" to chord.toJson(), "cycle" to J.bool(cycle))
        is Sequence -> J.case("sequence", "_0" to J.list(steps) { it.toJson() })
        is Text -> J.case("text", "_0" to J.str(text), "enter" to J.bool(enter))
        Arrows -> J.case("arrows")
        is Sticky -> J.case("sticky", "_0" to J.int(mods))
        NextTab -> J.case("nextTab")
        is Blurt -> J.case("blurt", "_0" to J.str(command.raw))
        is System -> J.case("system", "_0" to J.str(move.raw))
        Edit -> J.case("edit")
    }

    companion object {
        fun fromJson(e: JsonElement?): KeyAction? {
            val (name, o) = J.case(e) ?: return null
            return when (name) {
                "chord" -> Chord(RemoteChord.fromJson(o["_0"]) ?: return null, J.bool(o, "cycle") ?: return null)
                "sequence" -> Sequence(J.list(o, "_0") { RemoteStep.fromJson(it) } ?: return null)
                "text" -> Text(J.str(o, "_0") ?: return null, J.bool(o, "enter") ?: return null)
                "arrows" -> Arrows
                "sticky" -> Sticky(J.int(o, "_0")?.takeIf { it in 0..255 } ?: return null)
                "nextTab" -> NextTab
                "blurt" -> Blurt(RemoteBlurtCommand.from(J.str(o, "_0")) ?: return null)
                "system" -> System(RemoteSystemMove.from(J.str(o, "_0")) ?: return null)
                "edit" -> Edit
                else -> null
            }
        }
    }
}

data class KeySlot(
    val id: String = newID(),
    val action: KeyAction,
    /** what the key shows, large: "sf:name", "mark:name", or any text or emoji. null = the key's own name */
    val glyph: String? = null,
    /** the small line under it; null = the key's name where the large part is something else; "" = nothing */
    val caption: String? = null,
    /** what it's for, in the key list and to TalkBack. Never on the key */
    val hint: String? = null,
    /** columns wide. null = one */
    val span: Int? = null,
) {
    constructor(action: KeyAction, glyph: String? = null, caption: String? = null, hint: String? = null) :
        this(newID(), action, glyph, caption, hint, null)

    fun keyName(host: RemoteHost = RemoteHost.MAC): String? = when (action) {
        is KeyAction.Chord -> action.chord.label(host)
        is KeyAction.Sequence -> action.steps.mapNotNull { (it as? RemoteStep.Key)?.chord?.label(host) }.joinToString(" ")
        is KeyAction.Sticky -> RemoteModifiers.glyphs(action.mods, host)
        KeyAction.NextTab -> RemoteChord(RemoteModifiers.CONTROL, "Tab").label(host)
        else -> null
    }

    /** What the key shows, large. */
    fun face(host: RemoteHost = RemoteHost.MAC): String {
        glyph?.let { return it }
        return when {
            action is KeyAction.Chord && action.chord.mods == 0 && action.chord.key == "Return" -> "sf:return"
            action is KeyAction.Chord && action.chord.mods == 0 && action.chord.key == "Delete" -> "sf:delete.left"
            action is KeyAction.Text -> action.text.take(8)
            action is KeyAction.Arrows -> "sf:arrow.up.and.down.and.arrow.left.and.right"
            action is KeyAction.Blurt -> "sf:bird"
            action is KeyAction.System -> "sf:macwindow"
            action is KeyAction.Edit -> Deck.EDIT_GLYPH
            else -> keyName(host) ?: ""
        }
    }

    /** The small line: yours, or the key's name under an icon, so what's pressed is always there to read. */
    fun detail(host: RemoteHost = RemoteHost.MAC): String? {
        caption?.let { return it.ifEmpty { null } }
        val n = keyName(host) ?: return null
        // a key with nothing held, already named or drawn large (Home, PgUp, ⌦): its Mac symbol under it was a smudge nobody could
        // read (founder, 2026-11-27)
        val a = action
        if (a is KeyAction.Chord && a.chord.mods == 0 && glyph != null && !glyph.startsWith("mark:")) return null
        return if (glyph == null) null else n
    }

    /** What the key is called in lists. */
    fun title(host: RemoteHost = RemoteHost.MAC): String = hint ?: caption ?: keyName(host) ?: face(host)

    fun toJson(): JsonObject = J.obj(
        "id" to J.str(id), "action" to action.toJson(), "glyph" to J.str(glyph), "caption" to J.str(caption), "hint" to J.str(hint),
        "span" to J.int(span),
    )

    companion object {
        fun newID(): String = UUID.randomUUID().toString().uppercase()

        fun fromJson(e: JsonElement?): KeySlot? {
            val o = e as? JsonObject ?: return null
            return KeySlot(J.str(o, "id") ?: return null, KeyAction.fromJson(o["action"]) ?: return null, J.str(o, "glyph"), J.str(o, "caption"),
                J.str(o, "hint"), J.int(o, "span"))
        }
    }
}

/** One stretch of the list, with a tab that jumps to it. */
data class KeySection(val id: String = KeySlot.newID(), val name: String, val slots: List<KeySlot>, val columns: Int = Deck.COLUMNS) {
    constructor(name: String, slots: List<KeySlot>, columns: Int = Deck.COLUMNS) : this(KeySlot.newID(), name, slots, columns)

    fun toJson(): JsonObject = J.obj("id" to J.str(id), "name" to J.str(name), "slots" to J.list(slots) { it.toJson() }, "columns" to J.int(columns))

    companion object {
        fun fromJson(e: JsonElement?): KeySection? {
            val o = e as? JsonObject ?: return null
            return KeySection(J.str(o, "id") ?: return null, J.str(o, "name") ?: return null, J.list(o, "slots") { KeySlot.fromJson(it) } ?: return null,
                J.int(o, "columns") ?: return null)
        }
    }
}

/** What a new section can start with. `title` names it (the app localises). */
enum class SectionTemplate(val title: String) {
    EMPTY("Empty"), WRITING("Writing"), DESIGN("Design"), PRESENTING("Presenting"), SPREADSHEET("Spreadsheet"),
}

/** A group in the key picker. */
data class KeyGroup(val group: String, val slots: List<KeySlot>)

/**
 * The dock (always in reach, whatever the list is scrolled to; the talk key sits with it, outside these) and the sections. Immutable: the
 * editing functions return the changed deck.
 */
data class Deck(val dock: List<KeySlot>, val sections: List<KeySection>) {
    private data class Place(val section: Int?, val index: Int)

    private fun place(id: String): Place? {
        dock.indexOfFirst { it.id == id }.takeIf { it >= 0 }?.let { return Place(null, it) }
        sections.forEachIndexed { n, s -> s.slots.indexOfFirst { it.id == id }.takeIf { it >= 0 }?.let { return Place(n, it) } }
        return null
    }

    /** `from` takes `onto`'s place, the rest making room; with the dock in it, the two change places (the dock always has its keys). */
    fun move(from: String, onto: String): Deck {
        val a = place(from) ?: return this
        val b = place(onto) ?: return this
        val dock = dock.toMutableList()
        val slots = sections.map { it.slots.toMutableList() }
        when {
            a.section == null && b.section == null -> { val t = dock[a.index]; dock[a.index] = dock[b.index]; dock[b.index] = t }
            a.section == null -> { val t = dock[a.index]; dock[a.index] = slots[b.section!!][b.index]; slots[b.section][b.index] = t }
            b.section == null -> { val t = slots[a.section][a.index]; slots[a.section][a.index] = dock[b.index]; dock[b.index] = t }
            else -> {
                val s = slots[a.section].removeAt(a.index)
                slots[b.section].add(minOf(b.index, slots[b.section].size), s)
            }
        }
        return Deck(dock, sections.mapIndexed { i, s -> s.copy(slots = slots[i]) })
    }

    fun replace(id: String, slot: KeySlot): Deck {
        val i = dock.indexOfFirst { it.id == id }
        if (i >= 0) return copy(dock = dock.toMutableList().also { it[i] = slot })
        return copy(sections = sections.map { s -> s.copy(slots = s.slots.map { if (it.id == id) slot else it }) })
    }

    /** Off the pages; the dock keeps its keys. */
    fun remove(id: String): Deck = copy(sections = sections.map { s -> s.copy(slots = s.slots.filter { it.id != id }) })

    /** A key added to a section, at `index` (null: the end). */
    fun add(slot: KeySlot, section: String, index: Int? = null): Deck = copy(sections = sections.map { s ->
        if (s.id != section) s else s.copy(slots = s.slots.toMutableList().also { it.add((index ?: it.size).coerceIn(0, it.size), slot) })
    })

    /** A new section after the one at `after` (null: at the end), while there's room for one (MAX_SECTIONS). */
    fun addSection(name: String, slots: List<KeySlot> = emptyList(), after: Int? = null): Deck {
        if (sections.size >= MAX_SECTIONS) return this
        val at = after?.let { (it + 1).coerceIn(0, sections.size) } ?: sections.size
        return copy(sections = sections.toMutableList().also { it.add(at, KeySection(name, slots)) })
    }

    fun renameSection(id: String, name: String): Deck = copy(sections = sections.map { if (it.id == id) it.copy(name = name) else it })

    /** Never the last one. */
    fun removeSection(id: String): Deck = if (sections.size <= 1) this else copy(sections = sections.filter { it.id != id })

    fun toJson(): String = J.obj("dock" to J.list(dock) { it.toJson() }, "sections" to J.list(sections) { it.toJson() }, "dockOrder" to J.int(DOCK_ORDER)).toString()

    /**
     * Brought up to this version's defaults where it's still as it shipped, keeping the keys' own faces: a dock in the old order gets the new
     * one, an untouched Main and More the new ones (Record and Voice Note move from Main to More). Anything the user changed stays as it is.
     * `dockIsTheirs`: saved since the dock took its present order, so one that looks like an older order was put that way by its owner.
     */
    fun updated(host: RemoteHost, tablet: Boolean = false, dockIsTheirs: Boolean = false): Deck {
        val k = Keys(host, tablet)
        fun same(a: List<KeySlot>, b: List<KeySlot>) = a.map { it.action } == b.map { it.action }
        /** `want`'s keys in its order, each the one already here where there is one */
        fun reuse(have: List<KeySlot>, want: List<KeySlot>) = want.map { w -> have.firstOrNull { it.action == w.action } ?: w }
        var d = this
        if (!dockIsTheirs && !same(dock, k.dock()) && k.oldDocks().any { same(dock, it) }) d = d.copy(dock = reuse(dock, k.dock()))
        val main = d.sections.indexOfFirst { same(it.slots, k.oldMain()) }
        var moved = emptyList<KeySlot>()
        if (main >= 0) {
            val old = d.sections[main].slots
            val new = reuse(old, k.main())
            moved = old.filter { o -> new.none { it.action == o.action } }
            d = d.copy(sections = d.sections.toMutableList().also { it[main] = it[main].copy(slots = new) })
        }
        // only with Main: a Main its owner changed may still have Record and Voice Note, and they mustn't be on two pages
        val more = if (main >= 0) d.sections.indexOfFirst { same(it.slots, k.oldMore()) } else -1
        if (more >= 0) d =d.copy(sections = d.sections.toMutableList().also { it[more] = it[more].copy(slots = reuse(it[more].slots + moved, k.more())) })
        return d.copy(dock = d.dock.map(k::pictured), sections = d.sections.map { s -> s.copy(slots = s.slots.map(k::pictured)) })
    }

    companion object {
        const val COLUMNS = 6
        /** the four modifiers and ⇥, three that end things, and the space bar */
        const val DOCK_COUNT = 9
        /** Saved with a deck: the dock order it was saved under. None: before 2026-12-10, when esc changed places with the space bar. */
        private const val DOCK_ORDER = 2
        const val MAX_SECTIONS = 6

        /** Where the app keeps each platform's deck. */
        fun storeKey(host: RemoteHost): String = "deck.${host.raw}.v1"

        private fun parse(json: String): JsonObject? = try {
            J.format.parseToJsonElement(json) as? JsonObject
        } catch (_: Exception) {
            null
        }

        fun fromJson(json: String): Deck? {
            val o = parse(json) ?: return null
            return Deck(J.list(o, "dock") { KeySlot.fromJson(it) } ?: return null, J.list(o, "sections") { KeySection.fromJson(it) } ?: return null)
        }

        /** What was stored for this platform if it's whole, brought up to date where it's as it shipped (`updated`), else the defaults. */
        fun restore(json: String?, host: RemoteHost, tablet: Boolean = false): Deck {
            val d = json?.let { fromJson(it) }
            if (d == null || d.sections.isEmpty() || d.dock.size != DOCK_COUNT) return standard(host, tablet)
            return d.updated(host, tablet, dockIsTheirs = (J.int(parse(json)!!, "dockOrder") ?: 1) >= DOCK_ORDER)
        }

        val spaceBar: KeySlot get() = KeySlot(KeyAction.Chord(RemoteChord(0, "Space")), glyph = "sf:space", caption = "", hint = "Space")

        /** The defaults, per docs/design/remote-protocol.md §Default keys per host. `tablet`: its dock is one row, space before esc. */
        fun standard(host: RemoteHost = RemoteHost.MAC, tablet: Boolean = false): Deck {
            val k = Keys(host, tablet)
            return Deck(k.dock(), listOf(
                KeySection("Main", k.main()),
                KeySection("Letters", letterKeys(), columns = 10),
                KeySection("Symbols", symbolKeys(), columns = 10),
                KeySection("More", k.more()),
            ))
        }

        /** A page to start from, for a kind of work: its keys, or none. */
        fun template(t: SectionTemplate, host: RemoteHost = RemoteHost.MAC): List<KeySlot> = Keys(host).template(t)

        /** Everything the key picker offers, in groups. `edit`: the computer can change text by voice. */
        fun catalogue(host: RemoteHost = RemoteHost.MAC, edit: Boolean = true): List<KeyGroup> {
            val k = Keys(host)
            return listOf(
                KeyGroup("Main", k.editKeys() + k.switchKeys() + k.actionKeys()),
                KeyGroup("More", k.lessUsedKeys()),
                KeyGroup("Vibe Coding", k.vibeKeys()),
                KeyGroup("Switch", listOf(KeySlot(KeyAction.NextTab, glyph = "sf:rectangle.stack", hint = "Next Tab")) +
                    (1..4).map { chord(k.primary, "$it", "$it") } + k.systemKeys() + if (host == RemoteHost.MAC) emptyList() else movesKeys()),
                KeyGroup("Edit", k.editingKeys()),
                KeyGroup("Modifiers", k.modifierKeys()),
                KeyGroup("Browser", listOf(chord(k.primary, "=", "Zoom In", icon = "plus.magnifyingglass"), chord(k.primary, "-", "Zoom Out", icon = "minus.magnifyingglass"))),
                KeyGroup("Blurt", blurtKeys() + if (edit) listOf(edit()) else emptyList()),
                KeyGroup("Letters", letterKeys()),
                KeyGroup("Symbols", symbolKeys() + functionKeys()),
            )
        }

        /** For choosing a key's face: SF Symbol names, as on iOS. */
        val icons = listOf("doc.on.doc", "doc.on.clipboard", "scissors", "arrow.uturn.backward", "arrow.uturn.forward", "trash", "magnifyingglass", "link",
            "plus", "minus", "xmark", "checkmark", "star", "heart", "bolt", "flag", "bookmark", "tag", "pin", "paperclip", "folder", "doc",
            "terminal", "command", "keyboard", "globe", "safari", "gear", "wrench.and.screwdriver", "hammer", "ant", "sparkles", "brain",
            "bubble.left", "paperplane", "mic", "camera", "photo", "play", "pause", "stop", "forward", "backward", "sidebar.left",
            "macwindow", "square.split.2x1", "arrow.clockwise", "arrow.up.to.line", "arrow.down.to.line", "chevron.left", "chevron.right")

        // MARK: what it ships with

        private const val C = RemoteModifiers.CONTROL
        private const val A = RemoteModifiers.OPTION
        private const val S = RemoteModifiers.SHIFT
        private const val W = RemoteModifiers.COMMAND

        /** An icon where there's a good one, the key's name under it. No words for what it does: that depends on the app. */
        private fun chord(m: Int, k: String, hint: String? = null, cycle: Boolean = false, icon: String? = null, mark: String? = null, glyph: String? = null) =
            KeySlot(KeyAction.Chord(RemoteChord(m, k), cycle), glyph = icon?.let { "sf:$it" } ?: mark?.let { "mark:$it" } ?: glyph, hint = hint)

        private fun blurt(c: RemoteBlurtCommand, symbol: String, caption: String) = KeySlot(KeyAction.Blurt(c), glyph = "sf:$symbol", caption = caption, hint = caption)

        private fun sticky(m: Int, name: String) = KeySlot(KeyAction.Sticky(m), hint = name)

        private fun snap() = blurt(RemoteBlurtCommand.SNAP, "camera.viewfinder", "Snap")
        private fun record() = blurt(RemoteBlurtCommand.RECORD, "record.circle", "Record")
        private fun voiceNote() = blurt(RemoteBlurtCommand.VOICE_NOTE, "waveform", "Voice Note")
        private fun copyText() = blurt(RemoteBlurtCommand.COPY_TEXT, "text.viewfinder", "Copy Text")
        private fun translate() = blurt(RemoteBlurtCommand.TRANSLATE, "character.bubble", "Translate")
        private fun cards() = blurt(RemoteBlurtCommand.CARDS, "rectangle.stack", "Cards")

        const val EDIT_GLYPH = "mark:edit"
        /** On no page as shipped: it comes with the words a dictation typed (talk/EditLine.kt). */
        fun edit() = KeySlot(KeyAction.Edit, glyph = EDIT_GLYPH, caption = "Edit", hint = "Edit")

        private fun blurtKeys() = listOf(snap(), record(), voiceNote(), copyText(), translate(), cards())

        /** Only a computer has these: what a phone's keyboard can't type. */
        private fun functionKeys() = (1..12).map { chord(0, "F$it") } + listOf(
            chord(0, "Home", glyph = "Home"), chord(0, "End", glyph = "End"), chord(0, "PageUp", glyph = "PgUp"), chord(0, "PageDown", glyph = "PgDn"),
            chord(0, "ForwardDelete", "Forward Delete", icon = "delete.right"),
        )

        /** The named moves the host maps to its own (three fingers do them anyway). */
        private fun movesKeys() = listOf(
            KeySlot(KeyAction.System(RemoteSystemMove.MISSION_CONTROL), glyph = "sf:rectangle.3.group", caption = "All Windows"),
            KeySlot(KeyAction.System(RemoteSystemMove.APP_EXPOSE), glyph = "sf:rectangle.grid.2x2", caption = "App Windows"),
            KeySlot(KeyAction.System(RemoteSystemMove.SPACE_LEFT), glyph = "sf:arrow.left.square", caption = "Desktop Left"),
            KeySlot(KeyAction.System(RemoteSystemMove.SPACE_RIGHT), glyph = "sf:arrow.right.square", caption = "Desktop Right"),
        )

        /** The keyboard's own four rows, numbers on top. Plain keys, so a held or sticky modifier makes them shortcuts. Same everywhere. */
        private fun letterKeys() = "1234567890QWERTYUIOPASDFGHJKL;ZXCVBNM,./".map { chord(0, it.toString()) }

        /** What ⇧ makes of the number row and the rest of the punctuation: everything 字母 has no key for. Same everywhere. */
        private fun symbolKeys(): List<KeySlot> {
            val pairs = listOf(
                Triple("!", "1", true), Triple("@", "2", true), Triple("#", "3", true), Triple("$", "4", true), Triple("%", "5", true),
                Triple("^", "6", true), Triple("&", "7", true), Triple("*", "8", true), Triple("(", "9", true), Triple(")", "0", true),
                Triple("-", "-", false), Triple("_", "-", true), Triple("=", "=", false), Triple("+", "=", true), Triple("[", "[", false),
                Triple("]", "]", false), Triple("{", "[", true), Triple("}", "]", true), Triple("\\", "\\", false), Triple("|", "\\", true),
                Triple(":", ";", true), Triple("'", "'", false), Triple("\"", "'", true), Triple("<", ",", true), Triple(">", ".", true),
                Triple("?", "/", true), Triple("`", "`", false), Triple("~", "`", true),
            )
            return pairs.map { (g, k, s) -> KeySlot(KeyAction.Chord(RemoteChord(if (s) S else 0, k)), glyph = g, caption = "") }
        }
    }

    /** The keys that differ by platform. `primary` is what copy and paste are held with: ⌘ on a Mac, Ctrl elsewhere. */
    private class Keys(val host: RemoteHost, val tablet: Boolean = false) {
        val mac = host == RemoteHost.MAC
        val primary = if (mac) W else C
        /** the Windows / Super key's own name */
        val logo = RemoteModifiers.label(W, host)

        fun dock(): List<KeySlot> {
            val mods = if (mac) {
                listOf(sticky(C, "Control"), sticky(A, "Option"), sticky(W, "Command"), sticky(S, "Shift"))
            } else {
                listOf(sticky(C, "Control"), sticky(W, logo), sticky(A, "Alt"), sticky(S, "Shift"))
            }
            val esc = chord(0, "Escape", "Stop")
            // esc has the lower row's outer corner, where a thumb finds it without looking; between space and ⌫ it was hit by mistake from both
            // sides (docs/design/remote.md §Layout, 2026-12-10). A tablet's is as it was, space first
            return mods + KeySlot(KeyAction.Chord(RemoteChord(0, "Tab")), glyph = "sf:arrow.right.to.line", caption = "", hint = "Autocomplete") +
                (if (tablet) listOf(spaceBar, esc) else listOf(esc, spaceBar)) + listOf(chord(0, "Delete", "Delete"), chord(0, "Return", "Send"))
        }

        /** The dock as it shipped before: up to 2026-11-18 with space last, by the talk key; then, up to 2026-12-10, with space before esc. */
        fun oldDocks(): List<List<KeySlot>> {
            val five = dock().take(5)
            val four = Keys(host, tablet = true).dock().drop(5)
            return listOf(five + four.drop(1) + four[0], five + four)
        }

        fun main() = editKeys() + switchKeys() + actionKeys() + listOf(
            snap(), copyText(), translate(), cards(),
            chord(primary, "R", "Reload", icon = "arrow.clockwise"), chord(S, "Tab", "Previous Field", icon = "arrow.left.to.line"),
        )

        // Snip only in the picker on Windows: Snap does the same, and More stays one page
        fun more() = functionKeys() + systemKeys().filter { it.action != KeyAction.Chord(RemoteChord(W or S, "S")) } + listOf(record(), voiceNote())

        /** Main and More as they first shipped, Record and Voice Note on Main's last row. */
        fun oldMain() = editKeys() + switchKeys() + actionKeys() + blurtKeys()
        fun oldMore() = functionKeys() + systemKeys()

        /** Bold, Group, Play and the like show the key's own name: no icon either phone has says them well enough. */
        fun template(t: SectionTemplate): List<KeySlot> = when (t) {
            SectionTemplate.EMPTY -> emptyList()
            SectionTemplate.WRITING -> listOf(
                chord(primary or S, "V", "Paste as Plain Text", icon = "doc.on.clipboard"),
                chord(if (mac) A else C, "Delete", "Delete Word", icon = "delete.left"),
                save(), chord(primary, "B", "Bold"), chord(primary, "I", "Italic"),
                chord(primary, "U", "Underline"),
            )
            SectionTemplate.DESIGN -> listOf(
                chord(primary, "D", "Duplicate"), chord(primary, "G", "Group"),
                chord(primary or S, "G", "Ungroup"), save(),
                chord(S, "1", "Zoom to Fit", glyph = "⇧1"), chord(S, "0", "Actual Size", glyph = "⇧0"),
            )
            SectionTemplate.PRESENTING -> (if (mac) listOf(chord(W or A, "P", "Play"))
                else listOf(chord(0, "F5", "Play"), chord(S, "F5", "Play from Here"))) + listOf(
                chord(0, "PageUp", glyph = "PgUp"), chord(0, "PageDown", glyph = "PgDn"), chord(0, "B", "Black Screen"),
                chord(0, "Home", glyph = "Home"), chord(0, "End", glyph = "End"),
                chord(primary, "=", "Zoom In", icon = "plus.magnifyingglass"), chord(primary, "-", "Zoom Out", icon = "minus.magnifyingglass"),
                chord(primary, "0", "Actual Size"),
            ) + if (host == RemoteHost.WINDOWS) listOf(chord(W, "P", "Project")) else emptyList()
            SectionTemplate.SPREADSHEET -> listOf(
                chord(0, "F2", "Edit Cell"), chord(0, "ForwardDelete", "Clear", icon = "delete.right"), save(),
                if (mac) chord(A, "Left", "Previous Sheet") else chord(C, "PageUp", "Previous Sheet"),
                if (mac) chord(A, "Right", "Next Sheet") else chord(C, "PageDown", "Next Sheet"),
                chord(C, "Return", "Fill"),
            )
        }

        private fun save() = chord(primary, "S", "Save", icon = "square.and.arrow.down")

        fun editKeys() = listOf(
            chord(primary, "C", "Copy", icon = "doc.on.doc"), chord(primary, "V", "Paste", icon = "clipboard"),
            chord(primary, "X", "Cut", icon = "scissors"), chord(primary, "Z", "Undo", icon = "arrow.uturn.backward"),
            when (host) {
                RemoteHost.WINDOWS -> chord(C, "Y", "Redo", icon = "arrow.uturn.forward")
                else -> chord(primary or S, "Z", "Redo", icon = "arrow.uturn.forward")
            },
            chord(primary, "A", "Select All", mark = "selectAll"),
        )

        /** Between apps, windows, tabs, pages. Holding and sliding steps both ways, so there's no key for going back through apps. */
        fun switchKeys() = when (host) {
            RemoteHost.MAC -> listOf(
                chord(W, "Tab", "Apps", cycle = true, mark = "apps"), chord(W, "`", "Windows", cycle = true, icon = "macwindow.on.rectangle"),
                chord(W, "[", "Back", icon = "chevron.left"), chord(W, "]", "Forward", icon = "chevron.right"),
                chord(C or S, "Tab", "Previous Tab", cycle = true, mark = "tabPrevious"), chord(C, "Tab", "Next Tab", cycle = true, mark = "tabNext"),
            )
            else -> listOf(
                chord(A, "Tab", "Apps", cycle = true, mark = "apps"),
                if (host == RemoteHost.WINDOWS) chord(W, "Tab", "Task View", icon = "rectangle.3.group")
                else chord(A, "`", "Windows", cycle = true, icon = "macwindow.on.rectangle"),
                chord(A, "Left", "Back", icon = "chevron.left"), chord(A, "Right", "Forward", icon = "chevron.right"),
                chord(C or S, "Tab", "Previous Tab", cycle = true, mark = "tabPrevious"), chord(C, "Tab", "Next Tab", cycle = true, mark = "tabNext"),
            )
        }

        fun actionKeys() = if (mac) {
            listOf(
                chord(W, "F", "Find", icon = "doc.text.magnifyingglass"),
                // written out: what ⌘K does depends entirely on the app, and ⌃C mustn't look like ⌘W, which can close a terminal
                KeySlot(KeyAction.Chord(RemoteChord(W, "K")), glyph = "⌘K", caption = "", hint = "Inline Edit"),
                chord(W, "Space", "Spotlight", icon = "magnifyingglass"),
                KeySlot(KeyAction.Chord(RemoteChord(C, "C")), glyph = "⌃C", caption = "", hint = "Interrupt"),
                chord(W, "T", "New Tab", mark = "tabNew"), chord(W, "W", "Close Tab", mark = "tabClose"),
            )
        } else {
            listOf(
                chord(C, "F", "Find", icon = "doc.text.magnifyingglass"),
                chord(C, "K", "Inline Edit", icon = "pencil.line"),
                // the logo key alone: Start on Windows, Activities on GNOME
                chord(W, "", if (host == RemoteHost.WINDOWS) "Start" else "Activities", icon = "magnifyingglass"),
                // Ctrl+C is copy here, and on the first row; copy in a terminal is Ctrl+Shift+C
                chord(C or S, "C", "Copy in Terminal", mark = "copyTerminal"),
                chord(C, "T", "New Tab", mark = "tabNew"), chord(C, "W", "Close Tab", mark = "tabClose"),
            )
        }

        /** Up to 2026-12-25 those three were only written out ("Ctrl K"), where the keys beside them have a picture over the shortcut. One still as it
         *  shipped takes the picture; a face its owner chose stays. */
        fun pictured(s: KeySlot): KeySlot {
            val was = when ((s.action as? KeyAction.Chord)?.takeIf { !mac && !it.cycle }?.chord) {
                RemoteChord(C, "K") -> "Ctrl K"
                RemoteChord(W, "") -> logo
                RemoteChord(C or S, "C") -> "Ctrl ⇧C"
                else -> return s
            }
            if (s.glyph != was || s.caption != "") return s
            return s.copy(glyph = actionKeys().first { it.action == s.action }.glyph, caption = null)
        }

        fun blurtKeys() = Companion.blurtKeys()

        /** 更多's own: the computer's moves. */
        fun systemKeys(): List<KeySlot> = when (host) {
            RemoteHost.MAC -> movesKeys()
            RemoteHost.WINDOWS -> listOf(
                chord(W, "D", "Desktop", icon = "menubar.dock.rectangle"), chord(W, "E", "Files", icon = "folder"),
                chord(W, "L", "Lock", icon = "lock"), chord(A, "F4", "Close Window", icon = "xmark.square"),
                chord(C or S, "Escape", "Task Manager", icon = "gauge.with.dots.needle.33percent"),
                chord(W or S, "S", "Snip", icon = "scissors.badge.ellipsis"),
            )
            RemoteHost.LINUX -> listOf(
                chord(W, "D", "Desktop", icon = "menubar.dock.rectangle"), chord(W, "L", "Lock", icon = "lock"),
                chord(A, "F4", "Close Window", icon = "xmark.square"),
            )
        }

        /** Kept for whoever wants them on a key; not on one to begin with. */
        fun lessUsedKeys(): List<KeySlot> = if (mac) {
            listOf(
                chord(W, "R", "Reload", icon = "arrow.clockwise"), chord(W or S, "T", "Reopen Tab", icon = "arrow.uturn.backward.square"),
                chord(W, "S", "Save", icon = "square.and.arrow.down"), chord(W, "L", "Address", icon = "link"),
                chord(W or S, "[", "Previous Tab", icon = "chevron.left.square"), chord(W or S, "]", "Next Tab", icon = "chevron.right.square"),
                chord(A, "Delete", "Delete Word", icon = "delete.left"), chord(W, "Delete", "Delete to Line Start", icon = "delete.left.fill"),
                chord(W, "Return", "Accept", icon = "checkmark.circle"), chord(S, "Tab", "Previous Field", icon = "arrow.left.to.line"),
                chord(W, "P", "Open File", icon = "doc.badge.gearshape"), chord(W or S, "P", "Command Palette", icon = "command.square"),
                chord(W, "B", "Sidebar", icon = "sidebar.left"), chord(W, "J", "Terminal Panel", icon = "rectangle.bottomthird.inset.filled"),
                chord(C, "O", "Transcript", icon = "text.justify.left"), chord(C, "R", "History", icon = "clock.arrow.circlepath"),
                chord(C, "L", "Clear Screen", icon = "eraser"),
                chord(A, "L", "Change Style", icon = "text.badge.checkmark"),
                chord(C, "Space", "Input Source", icon = "globe"),
                KeySlot(KeyAction.System(RemoteSystemMove.FIND_CURSOR), glyph = "sf:scope", caption = "Find Pointer"),
            )
        } else {
            listOf(
                chord(0, "F5", "Reload", icon = "arrow.clockwise"), chord(C or S, "T", "Reopen Tab", icon = "arrow.uturn.backward.square"),
                chord(C, "S", "Save", icon = "square.and.arrow.down"), chord(A, "D", "Address", icon = "link"),
                chord(C, "PageUp", "Previous Tab", icon = "chevron.left.square"), chord(C, "PageDown", "Next Tab", icon = "chevron.right.square"),
                chord(C, "Delete", "Delete Word", icon = "delete.left"),
                chord(C, "Return", "Accept", icon = "checkmark.circle"), chord(S, "Tab", "Previous Field", icon = "arrow.left.to.line"),
                chord(C, "P", "Open File", icon = "doc.badge.gearshape"), chord(C or S, "P", "Command Palette", icon = "command.square"),
                chord(C, "B", "Sidebar", icon = "sidebar.left"), chord(C, "J", "Terminal Panel", icon = "rectangle.bottomthird.inset.filled"),
                chord(C, "O", "Transcript", icon = "text.justify.left"), chord(C, "R", "History", icon = "clock.arrow.circlepath"),
                chord(C, "L", "Clear Screen", icon = "eraser"),
                chord(A, "L", "Change Style", icon = "text.badge.checkmark"),
                chord(W, "Space", "Input Source", icon = "globe"),
                KeySlot(KeyAction.System(RemoteSystemMove.FIND_CURSOR), glyph = "sf:scope", caption = "Find Pointer"),
            )
        }

        fun vibeKeys() = listOf(
            chord(C, "B", "Background", icon = "square.2.layers.3d"),
            chord(C, "J", "New Line", icon = "return.left"),
            KeySlot(KeyAction.Sequence(listOf(RemoteStep.Key(RemoteChord(0, "Escape")), RemoteStep.Wait(90), RemoteStep.Key(RemoteChord(0, "Escape")))),
                glyph = "esc esc", hint = "Rewind"),
            chord(0, "1", "Option 1"), chord(0, "2", "Option 2"), chord(0, "3", "Option 3"),
            chord(primary or S, "Delete", "Reject", icon = "xmark.circle"),
            chord(primary, "I", "Composer", icon = "text.bubble"),
            chord(C, "`", "Terminal", icon = "terminal"),
        )

        fun editingKeys() = listOf(
            chord(0, "Return", "Send"), chord(S, "Return", "New Line", icon = "return.left"), chord(0, "Space", "Space"),
            KeySlot(KeyAction.Arrows, hint = "Arrows"),
            chord(0, "Up"), chord(0, "Down"), chord(0, "Left"), chord(0, "Right"),
            if (mac) chord(W, "Left", "Line Start", icon = "arrow.left.to.line") else chord(0, "Home", "Line Start", icon = "arrow.left.to.line"),
            if (mac) chord(W, "Right", "Line End", icon = "arrow.right.to.line") else chord(0, "End", "Line End", icon = "arrow.right.to.line"),
            chord(if (mac) A else C, "Left", "Word Left", icon = "arrow.left"), chord(if (mac) A else C, "Right", "Word Right", icon = "arrow.right"),
        )

        fun modifierKeys() = if (mac) {
            listOf(sticky(W, "Command"), sticky(S, "Shift"), sticky(A, "Option"), sticky(C, "Control"), sticky(W or S, "Command Shift"))
        } else {
            listOf(sticky(W, logo), sticky(S, "Shift"), sticky(A, "Alt"), sticky(C, "Control"), sticky(C or S, "Control Shift"))
        }
    }
}
