package com.ct921.topview

/** one of the text-to-speech engine's voices, as the engine describes it. [online]: it's made on the internet */
data class VoiceInfo(val name: String, val language: String, val country: String, val online: Boolean = false, val installed: Boolean = true) {
    val onPhone get() = installed && !online
}

/**
 * TOP: which voice says what's ahead on the freeway (ReminderVoice.kt). The words say where the car is: one that's on the phone, and one on the
 * internet only where that's allowed. Chinese is spoken in Taiwan's accent, which isn't given up for one that's on the phone: another one only
 * from an engine that has none of Taiwan's, China's as well as Singapore's or Malaysia's. For English any accent will do: one that's on the phone
 * goes before America's online. Of those alike the engine's own is first, then America's.
 *
 * Nothing of Android in here: scripts/test_kotlin.sh runs its tests.
 */
object VoiceChoice {
    enum class Without { ONLY_ONLINE, NO_VOICE }

    /** [voice]: null with neither of the others is the engine's own, which it says nothing of */
    data class Choice(val voice: VoiceInfo? = null, val online: Boolean = false, val without: Without? = null)

    private val MANDARIN = setOf("zh", "zho", "chi", "cmn")
    private val TAIWAN = setOf("TW", "TWN")
    private val CANTONESE = setOf("HK", "HKG", "MO", "MAC") // what engines have as zh there
    private val ENGLISH = setOf("en", "eng")
    private val AMERICA = setOf("US", "USA")

    /**
     * [known]: the engine takes the language. It may not for one whose voices are all on the internet, or aren't downloaded.
     * [own]: what it would speak it with, by its settings: also in another accent
     */
    fun choose(chinese: Boolean, known: Boolean, own: VoiceInfo?, voices: List<VoiceInfo>, mayBeOnline: Boolean): Choice {
        val all = (listOfNotNull(own) + voices.sortedWith(compareBy({ it.country !in AMERICA }, { it.name }))).filter { speaks(it, chinese) }
        val fit = if (chinese) all.filter { it.country in TAIWAN }.ifEmpty { all } else all
        val there = fit.firstOrNull { it.onPhone }
        return when {
            there != null -> Choice(there)
            fit.isEmpty() && (!known || own != null) -> Choice(without = Without.NO_VOICE)
            !mayBeOnline -> Choice(without = Without.ONLY_ONLINE)
            // one that isn't downloaded the engine may get, or have made online
            else -> Choice(fit.firstOrNull { it.online } ?: fit.firstOrNull(), online = true)
        }
    }

    private fun speaks(voice: VoiceInfo, chinese: Boolean) =
        if (chinese) voice.language in MANDARIN && voice.country !in CANTONESE else voice.language in ENGLISH
}
