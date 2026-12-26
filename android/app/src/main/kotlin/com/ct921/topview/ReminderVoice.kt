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

    /** [answer]: whether it's heard, once */
    private class Sentence(val text: String, val languages: List<Locale>, private var answer: ((Boolean) -> Unit)?) {
        fun heard(heard: Boolean) {
            answer?.invoke(heard)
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
    fun speak(text: String, chinese: Boolean, answer: (Boolean) -> Unit) {
        stop()
        val s = Sentence(text, if (chinese) CHINESE else ENGLISH, answer)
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
        sentence?.heard(false)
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

    private fun fail(why: String) {
        Log.w(TAG, "voice: $why")
        stop()
    }

    private fun onEngine(status: Int) {
        val e = engine ?: return
        if (status != TextToSpeech.SUCCESS) {
            // looked for again with the next sentence
            e.shutdown()
            engine = null
            fail("no engine: $status")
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
        if (s.languages.none { e.setLanguage(it) >= TextToSpeech.LANG_AVAILABLE }) return fail("no ${s.languages.first()}")
        preferOffline(e)
        if (e.synthesizeToFile(s.text, Bundle(), file, "$count") != TextToSpeech.SUCCESS) fail("synthesis refused")
    }

    /** when the engine would have the words spoken on the internet: a voice of the same language that's on the phone, if there's one. They say
     *  where the car is */
    private fun preferOffline(e: TextToSpeech) {
        try {
            val own = e.voice ?: return
            if (!own.isNetworkConnectionRequired) return
            val there = e.voices.orEmpty().filter {
                !it.isNetworkConnectionRequired && it.locale.language == own.locale.language && it.locale.country == own.locale.country &&
                    it.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true
            }
            there.minByOrNull { it.name }?.let { e.setVoice(it) }
        } catch (x: Exception) {
            Log.w(TAG, "voice", x) // some engines don't list them
        }
    }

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
            s.heard(true)
        } catch (e: Exception) {
            fail("$e")
        }
    }
}
