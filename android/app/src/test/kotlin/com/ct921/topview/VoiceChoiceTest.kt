package com.ct921.topview

import com.ct921.topview.VoiceChoice.Choice
import com.ct921.topview.VoiceChoice.Without

// which voice says what's ahead on the freeway (VoiceChoice.kt). Run by scripts/test_kotlin.sh

private val taiwan = VoiceInfo("cmn-tw-x-a-local", "zh", "TW")
private val taiwanOnline = VoiceInfo("cmn-tw-x-a-network", "zh", "TW", online = true)
private val taiwanToGet = VoiceInfo("zh-TW-language", "zh", "TW", installed = false)
private val china = VoiceInfo("cmn-cn-x-a-local", "zh", "CN")
private val chinaOnline = VoiceInfo("cmn-cn-x-a-network", "zh", "CN", online = true)
private val singapore = VoiceInfo("cmn-sg-x-a-local", "zh", "SG")
private val malaysia = VoiceInfo("cmn-my-x-a-local", "zh", "MY")
private val hongKong = VoiceInfo("yue-hk-x-a-local", "zh", "HK")
private val macao = VoiceInfo("yue-mo-x-a-local", "zh", "MO")
private val american = VoiceInfo("en-us-x-a-local", "en", "US")
private val americanOnline = VoiceInfo("en-us-x-a-network", "en", "US", online = true)
private val british = VoiceInfo("en-gb-x-a-local", "en", "GB")

private val onlyOnline = Choice(without = Without.ONLY_ONLINE)
private val noVoice = Choice(without = Without.NO_VOICE)

private var wrong = 0

/** without the internet, and with it allowed */
private fun check(what: String, chinese: Boolean, own: VoiceInfo?, voices: List<VoiceInfo>, offline: Choice, online: Choice, known: Boolean = own != null) {
    for ((allowed, expected) in listOf(false to offline, true to online)) {
        val got = VoiceChoice.choose(chinese, known, own, voices, allowed)
        if (got == expected) continue
        wrong++
        println("$what, internet ${if (allowed) "" else "not "}allowed:\n  expected $expected\n  got      $got")
    }
}

fun main() {
    fun chinese(what: String, own: VoiceInfo?, voices: List<VoiceInfo>, offline: Choice, online: Choice, known: Boolean = own != null) =
        check(what, true, own, voices, offline, online, known)

    val everything = listOf(hongKong, chinaOnline, china, taiwanOnline, taiwanToGet, taiwan, american)
    val other = VoiceInfo("cmn-tw-x-b-local", "zh", "TW")
    chinese("the engine's own, on the phone", other, everything + other, Choice(other), Choice(other))
    chinese("its own is online, there's one on the phone", taiwanOnline, everything, Choice(taiwan), Choice(taiwan))
    chinese("its own is China's", china, everything, Choice(taiwan), Choice(taiwan))
    chinese("called otherwise", null, listOf(VoiceInfo("a", "cmn", "TWN")), Choice(VoiceInfo("a", "cmn", "TWN")), Choice(VoiceInfo("a", "cmn", "TWN")))

    // Taiwan's accent isn't given up
    chinese("Taiwan's only online", taiwanOnline, listOf(china, taiwanOnline), onlyOnline, Choice(taiwanOnline, online = true))
    chinese("the same, its own is China's", china, listOf(china, taiwanOnline), onlyOnline, Choice(taiwanOnline, online = true))
    chinese("Taiwan's not downloaded", china, listOf(china, taiwanToGet), onlyOnline, Choice(taiwanToGet, online = true))
    chinese("not downloaded, or online", taiwanToGet, listOf(taiwanToGet, taiwanOnline), onlyOnline, Choice(taiwanOnline, online = true))
    chinese("the engine has none of it", china, listOf(hongKong, china, american), Choice(china), Choice(china))
    chinese("nor China's on the phone", chinaOnline, listOf(chinaOnline), onlyOnline, Choice(chinaOnline, online = true))
    chinese("nor China's: Singapore's", singapore, listOf(hongKong, singapore), Choice(singapore), Choice(singapore))
    chinese("or Malaysia's", null, listOf(macao, malaysia), Choice(malaysia), Choice(malaysia))
    chinese("Taiwan's before them", singapore, listOf(malaysia, singapore, taiwan), Choice(taiwan), Choice(taiwan))
    chinese("nor given up for them", singapore, listOf(singapore, taiwanOnline), onlyOnline, Choice(taiwanOnline, online = true))
    chinese("Cantonese isn't it", hongKong, listOf(hongKong, macao), noVoice, noVoice)

    // the engine doesn't take the language
    chinese("but has it online", null, listOf(taiwanOnline, american), onlyOnline, Choice(taiwanOnline, online = true))
    chinese("not downloaded", null, listOf(taiwanToGet, american), onlyOnline, Choice(taiwanToGet, online = true))
    chinese("nothing of it", null, listOf(american), noVoice, noVoice)
    chinese("no voices at all", null, emptyList(), noVoice, noVoice)
    // it takes it, and doesn't say with what
    chinese("nobody knows where it's made", null, emptyList(), onlyOnline, Choice(online = true), known = true)

    check("English", false, american, listOf(british, american), Choice(american), Choice(american))
    check("America's first", false, americanOnline, listOf(british, american, americanOnline), Choice(american), Choice(american))
    check("the engine's own before that", false, british, listOf(british, american), Choice(british), Choice(british))
    check("on the phone before America's online", false, americanOnline, listOf(china, british, americanOnline), Choice(british), Choice(british))
    check("only online", false, americanOnline, listOf(taiwan, americanOnline), onlyOnline, Choice(americanOnline, online = true))
    check("none", false, null, listOf(taiwan), noVoice, noVoice)

    if (wrong > 0) throw AssertionError("$wrong wrong")
    println("VoiceChoice: as it should be")
}
