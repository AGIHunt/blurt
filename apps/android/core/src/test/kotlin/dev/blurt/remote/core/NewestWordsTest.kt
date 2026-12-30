package dev.blurt.remote.core

import kotlin.test.Test
import kotlin.test.assertEquals

class NewestWordsTest {
    private fun from(t: String, cut: Int) = t.substring(NewestWords.start(t, cut))

    @Test fun theFirstWordIsWhole() {
        val t = "make the introduction shorter"
        assertEquals("shorter", from(t, t.indexOf("duction")))
        assertEquals("introduction shorter", from(t, t.indexOf("introduction")), "a cut between words stays")
        assertEquals("introduction shorter", from(t, t.indexOf(" introduction")), "without the space")
        assertEquals(t, from(t, 0))
        assertEquals("größer bitte", from("viel größer bitte", 2))
    }

    @Test fun chineseBreaksAnywhere() {
        assertEquals("短一点", from("最后一句短一点", 4))
        assertEquals("改成中文", from("把 Reload 改成中文", 5))
    }

    @Test fun oneLongWordIsCutAfterAll() {
        assertEquals("ddd", from("aaabbbcccddd", 9))
        assertEquals("", from("abc", 9))
        assertEquals("b", from("\uD83D\uDE00b", 1), "not half an emoji")
    }

    @Test fun aCommaDoesntComeFirst() {
        assertEquals("记得带上笔记。", "在会议室，记得带上笔记。".let { it.substring(NewestWords.start(it, 4)) })
        assertEquals("。", "在会议室。".let { it.substring(NewestWords.start(it, 4)) }, "nothing else is left")
    }
}
