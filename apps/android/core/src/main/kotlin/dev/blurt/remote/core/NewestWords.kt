// The words being said, where only so many fit: the newest ones, and the first of them whole.
package dev.blurt.remote.core

object NewestWords {
    /** Where to start instead of `cut`, so it isn't inside a word: after the rest of that word and the space behind it. Chinese and Japanese
     *  break anywhere. A last word too long to fit is cut after all. */
    fun start(text: CharSequence, cut: Int): Int {
        if (cut <= 0 || cut >= text.length) return cut.coerceIn(0, text.length)
        val whole = if (text[cut].isLowSurrogate()) cut + 1 else cut      // not half an emoji
        var i = whole
        if (inWord(text[i - 1])) while (i < text.length && inWord(text[i])) i++
        // nor at the comma that ended what's left out
        while (i < text.length && (text[i].isWhitespace() || text[i] in ENDS)) i++
        return if (i < text.length) i else whole
    }

    private const val ENDS = "，。、；：！？”）,.;:!?)"

    private fun inWord(c: Char): Boolean = !c.isWhitespace() && (c.code < 128 || Character.UnicodeScript.of(c.code) in spaced)

    /** scripts that put a space between words */
    private val spaced = setOf(Character.UnicodeScript.LATIN, Character.UnicodeScript.CYRILLIC, Character.UnicodeScript.GREEK,
        Character.UnicodeScript.HANGUL, Character.UnicodeScript.ARABIC, Character.UnicodeScript.HEBREW)
}
