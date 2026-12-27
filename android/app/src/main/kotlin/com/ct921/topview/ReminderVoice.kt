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

    /** ONLINE_FAILED: none on the phone, and the internet didn't bring it */
    enum class Answer { HEARD, NOT_HEARD, ONLY_ONLINE, NO_VOICE, ONLINE_FAILED }

    /** [online]: may be made by the engine's service on the internet. [answer]: how it went, once */
    private class Sentence(val text: String, val chinese: Boolean, val online: Boolean, private var answer: ((Answer) -> Unit)?) {
        val languages = if (chinese) CHINESE else ENGLISH
        var madeOnline = false // by the voice it has, once it has one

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

    private fun fail(why: String, answer: Answer? = null) {
        Log.w(TAG, "voice: $why")
        sentence?.let { it.ended(answer ?: if (it.madeOnline) Answer.ONLINE_FAILED else Answer.NOT_HEARD) }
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
        if (!useVoice(e, s)) return
        if (e.synthesizeToFile(s.text, Bundle(), file, "$count") != TextToSpeech.SUCCESS) fail("synthesis refused")
    }

    /** VoiceChoice.kt's, by what the engine says of its voices. False: none, and the sentence has its answer */
    private fun useVoice(e: TextToSpeech, s: Sentence): Boolean {
        // Taiwan's, and not only that it has some Chinese, which is another accent's then
        val known = listOf(TextToSpeech.LANG_COUNTRY_AVAILABLE, TextToSpeech.LANG_AVAILABLE).any { least ->
            s.languages.any { e.setLanguage(it) >= least }
        }
        val (own, voices) = try {
            Pair<Voice?, Set<Voice>>(if (known) e.voice else null, e.voices.orEmpty())
        } catch (x: Exception) {
            Log.w(TAG, "voice", x) // some engines don't list them
            Pair<Voice?, Set<Voice>>(null, emptySet())
        }
        val choice = VoiceChoice.choose(s.chinese, known, own?.let(::describe), voices.map(::describe), s.online)
        val without = when (choice.without) {
            VoiceChoice.Without.ONLY_ONLINE -> Answer.ONLY_ONLINE
            VoiceChoice.Without.NO_VOICE -> Answer.NO_VOICE
            null -> null
        }
        if (without != null) {
            fail("$without", without)
            return false
        }
        s.madeOnline = choice.online
        val name = choice.voice?.name
        if (name == null || name == own?.name) return true
        val voice = voices.firstOrNull { it.name == name }
        if (voice != null && e.setVoice(voice) == TextToSpeech.SUCCESS) return true
        fail("voice $name refused") // its own instead could be one on the internet, or in another accent
        return false
    }

    private fun describe(voice: Voice) = VoiceInfo(
        voice.name,
        voice.locale.language,
        voice.locale.country,
        online = voice.isNetworkConnectionRequired,
        installed = voice.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true,
    )

    private fun play() {
        val s = sentence ?: return
        s.madeOnline = false // what goes wrong from here on isn't the internet's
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
