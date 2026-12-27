package com.ct921.topview

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import android.util.Log
import java.io.File
import java.util.Locale

/**
 * TOP: the traffic ahead on the freeway, spoken (lib/top/services/reminders.dart), by the phone's text-to-speech. Into a file
 * first, which is then played on the phone's own speaker like the other reminders (ReminderSound.kt says why): the engine
 * itself plays where the music goes.
 */
class ReminderVoice(context: Context) {
    companion object {
        private const val TAG = "topview"
        private const val LONGEST = 8000L // ms until it's to be heard: later it isn't true any more

        /** engines call Taiwan's Mandarin by either of the first two */
        private val CHINESE = listOf(Locale("zh", "TW"), Locale("cmn", "TW"), Locale("zh", "CN"))
        private val ENGLISH = listOf(Locale.US)
    }

    enum class Answer { HEARD, NOT_HEARD, ONLY_ONLINE, NO_VOICE }

    /** [online]: may be made by the engine's service on the internet. [answer]: how it went, once */
    private class Sentence(val text: String, val chinese: Boolean, val online: Boolean, private var answer: ((Answer) -> Unit)?) {
        val languages = if (chinese) CHINESE else ENGLISH

        fun ended(how: Answer) {
            answer?.invoke(how)
            answer = null
        }
    }

    private val app = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())
    private val speaker = PhoneSpeaker(app, AudioAttributes.CONTENT_TYPE_SPEECH)
    private val file = File(app.cacheDir, "reminder_voice.wav")
    private var engine: TextToSpeech? = null
    private var ready = false
    private var sentence: Sentence? = null
    private var count = 0
    private var player: MediaPlayer? = null

    /** instead of the one before it, if that's still going on */
    fun speak(text: String, chinese: Boolean, online: Boolean, answer: (Answer) -> Unit) {
        stop()
        val s = Sentence(text, chinese, online, answer)
        sentence = s
        handler.postDelayed(tooSlow, LONGEST)
        try {
            if (ready) {
                synthesize()
            } else if (engine == null) {
                // it may answer before the constructor is through
                var made: TextToSpeech? = null
                made = TextToSpeech(app) { status -> handler.post { if (made != null && engine === made) onEngine(status) } }
                engine = made
            }
        } catch (e: Exception) {
            fail("$e")
        }
    }

    private val tooSlow = Runnable {
        if (player != null) return@Runnable
        if (!ready) {
            // it never answered: another one with the next sentence
            engine?.shutdown()
            engine = null
        }
        fail("too slow")
    }

    fun stop() {
        handler.removeCallbacks(tooSlow)
        sentence?.ended(Answer.NOT_HEARD)
        sentence = null
        count++ // what the engine still says of the last one isn't about the next
        player?.release()
        player = null
        speaker.done()
        try {
            if (ready) engine?.stop()
        } catch (e: Exception) {
            Log.w(TAG, "voice", e)
        }
    }

    fun close() {
        stop()
        engine?.shutdown()
        engine = null
        ready = false
    }

    private fun fail(why: String, answer: Answer = Answer.NOT_HEARD) {
        Log.w(TAG, "voice: $why")
        sentence?.ended(answer)
        stop()
    }

    private fun onEngine(status: Int) {
        val e = engine ?: return
        if (status != TextToSpeech.SUCCESS) {
            // looked for again with the next sentence
            e.shutdown()
            engine = null
            fail("no engine: $status", Answer.NO_VOICE)
            return
        }
        ready = true
        e.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}

            override fun onDone(id: String?) {
                handler.post { if (id == "$count") play() }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(id: String?) = onError(id, 0)

            override fun onError(id: String?, code: Int) {
                handler.post { if (id == "$count") fail("synthesis: $code") }
            }
        })
        if (sentence != null) synthesize()
    }

    private fun synthesize() {
        val e = engine ?: return
        val s = sentence ?: return
        val without = pickVoice(e, s)
        if (without != null) return fail("$without", without)
        if (e.synthesizeToFile(s.text, Bundle(), file, "$count") != TextToSpeech.SUCCESS) fail("synthesis refused")
    }

    /** the engine's voice for the sentence, going by what it says of its voices: one that's on the phone, as the words say where the car is, and
     *  one on the internet only where that's allowed. Null when there's one, else why not */
    private fun pickVoice(e: TextToSpeech, s: Sentence): Answer? {
        val language = s.languages.firstOrNull { e.setLanguage(it) >= TextToSpeech.LANG_AVAILABLE }
        val (own, voices) = try {
            Pair<Voice?, Set<Voice>>(if (language != null) e.voice else null, e.voices.orEmpty())
        } catch (x: Exception) {
            Log.w(TAG, "voice", x) // some engines don't list them
            Pair<Voice?, Set<Voice>>(null, emptySet())
        }
        if (own != null && isOffline(own)) return null

        // an engine also says it has none of a language whose voices are all on the internet, or aren't downloaded
        val languages = if (language != null) listOf(own?.locale ?: language) else s.languages

        // Taiwan's accent isn't replaced by another one of Chinese. For English any will do
        fun best(fits: (Voice) -> Boolean) = languages.firstNotNullOfOrNull { l ->
            voices.filter { fits(it) && it.locale.language == l.language && (it.locale.country == l.country || !s.chinese) }
                .minWithOrNull(compareBy({ it.locale.country != l.country }, { it.name }))
        }
        val there = best(::isOffline)
        if (there != null && e.setVoice(there) == TextToSpeech.SUCCESS) return null
        val online = own?.takeIf { it.isNetworkConnectionRequired } ?: best { it.isNetworkConnectionRequired }
        return when {
            online == null && language == null -> Answer.NO_VOICE
            !s.online -> Answer.ONLY_ONLINE
            online != null && (online == own || e.setVoice(online) == TextToSpeech.SUCCESS) -> null
            language != null -> null // it may get one from the internet by itself
            else -> Answer.NO_VOICE
        }
    }

    private fun isOffline(voice: Voice) =
        !voice.isNetworkConnectionRequired && voice.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true

    private fun play() {
        val s = sentence ?: return
        try {
            val p = MediaPlayer()
            player = p
            p.setAudioAttributes(speaker.attributes)
            p.setDataSource(file.absolutePath)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) speaker.device?.let { p.setPreferredDevice(it) }
            p.setOnCompletionListener { stop() }
            p.setOnErrorListener { _, what, extra ->
                fail("player: $what $extra")
                true
            }
            p.prepare()
            speaker.lowerOthers()
            p.start()
            s.ended(Answer.HEARD)
        } catch (e: Exception) {
            fail("$e")
        }
    }
}
