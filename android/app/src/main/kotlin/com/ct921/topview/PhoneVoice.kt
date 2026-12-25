package com.ct921.topview

import android.app.Activity
import android.content.Context
import android.content.Intent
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
 * TOP: sentences in this phone's own voice, for the device to say itself (lib/top/services/phone_voice.dart): the phone's voices
 * with Taiwan's accent, and a sentence spoken by one of them into a file, handed over or played here. One at a time: another one ends
 * the one before. Google's engine, whichever the phone's own is: it's the one people know from Google Maps, and the phone makers' own
 * often have no Taiwan's accent.
 */
class PhoneVoice(context: Context) {
    companion object {
        private const val TAG = "topview"
        private const val LONGEST = 20000L // ms for one sentence: a voice from the internet takes its time
        private const val GOOGLE = "com.google.android.tts"
        private const val DEFAULT = "-language" // how its voice for a language ends that follows the engine's settings

        /** engines call Taiwan's Mandarin by either */
        private val TAIWAN = listOf(Locale("zh", "TW"), Locale("cmn", "TW"))
        private val MANDARIN = setOf("zh", "zho", "chi", "cmn")
        private val COUNTRY = setOf("TW", "TWN")
    }

    private val app = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())
    private val speaker = PhoneSpeaker(app, AudioAttributes.CONTENT_TYPE_SPEECH)
    private val file = File(app.cacheDir, "phone_voice.wav")
    private var engine: TextToSpeech? = null
    private var ready = false
    private var waiting: (() -> Unit)? = null // for the engine
    private var spoken: ((File?) -> Unit)? = null // the sentence the engine is at
    private var count = 0
    private var player: MediaPlayer? = null

    /** the voices' names, "" for one the engine doesn't name. None: it has no such voice. Null: there's no engine */
    fun voices(answer: (List<String>?) -> Unit) = withEngine { e -> answer(e?.let { names(it) }) }

    /** the sentence as a WAV file's bytes, null when it couldn't */
    fun synthesize(text: String, voice: String, answer: (ByteArray?) -> Unit) = speak(text, voice) { made ->
        answer(made?.let { file ->
            try {
                file.readBytes()
            } catch (e: Exception) {
                Log.w(TAG, "phone voice", e)
                null
            }
        })
    }

    /** on the phone's own speaker. Whether it's heard */
    fun listen(text: String, voice: String, answer: (Boolean) -> Unit) = speak(text, voice) { made -> answer(made != null && play(made)) }

    /** the screen where the engine gets its voices. False when there's none */
    fun getVoices(from: Activity): Boolean = listOf(GOOGLE, null).any { engine ->
        try {
            from.startActivity(Intent(TextToSpeech.Engine.ACTION_INSTALL_TTS_DATA).setPackage(engine))
            true
        } catch (e: Exception) {
            false
        }
    }

    fun close() {
        stop()
        val asked = waiting
        waiting = null
        engine?.shutdown()
        engine = null
        ready = false
        asked?.invoke()
        file.delete()
    }

    private fun stop() {
        handler.removeCallbacks(tooSlow)
        count++ // what the engine still says of the last one isn't about the next
        player?.release()
        player = null
        speaker.done()
        try {
            if (ready) engine?.stop()
        } catch (e: Exception) {
            Log.w(TAG, "phone voice", e)
        }
        finish(null)
    }

    private fun finish(made: File?) {
        handler.removeCallbacks(tooSlow)
        val answer = spoken
        spoken = null
        answer?.invoke(made)
    }

    private val tooSlow = Runnable {
        Log.w(TAG, "phone voice: too slow")
        if (ready) stop() else close()
    }

    /** [use] once it's up, with null when there's none */
    private fun withEngine(use: (TextToSpeech?) -> Unit) {
        waiting?.let { before ->
            waiting = null
            before()
        }
        if (ready) return use(engine)
        waiting = { use(if (ready) engine else null) }
        handler.removeCallbacks(tooSlow)
        handler.postDelayed(tooSlow, LONGEST)
        if (engine != null) return
        try {
            // it may answer before the constructor is through
            var made: TextToSpeech? = null
            // without Google's, Android takes the phone's own
            made = TextToSpeech(app, { status -> handler.post { if (made != null && engine === made) onEngine(status) } }, GOOGLE)
            engine = made
        } catch (e: Exception) {
            Log.w(TAG, "phone voice", e)
            close()
        }
    }

    private fun onEngine(status: Int) {
        handler.removeCallbacks(tooSlow)
        val e = engine ?: return
        if (status != TextToSpeech.SUCCESS) {
            Log.w(TAG, "phone voice: no engine: $status")
            return close()
        }
        ready = true
        e.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String?) {}

            override fun onDone(id: String?) {
                handler.post { if (id == "$count") finish(file) }
            }

            @Deprecated("Deprecated in Java")
            override fun onError(id: String?) = onError(id, 0)

            override fun onError(id: String?, code: Int) {
                handler.post {
                    if (id == "$count") {
                        Log.w(TAG, "phone voice: $code")
                        finish(null)
                    }
                }
            }
        })
        val asked = waiting
        waiting = null
        asked?.invoke()
    }

    /** the ones on the phone; those from the internet only without them: they're the same ones */
    private fun taiwanese(e: TextToSpeech): List<Voice> {
        val all: Collection<Voice> = try {
            e.voices
        } catch (x: Exception) {
            null // some engines
        } ?: emptySet()
        val there = all.filter {
            it.locale.country.uppercase(Locale.ROOT) in COUNTRY && it.locale.language.lowercase(Locale.ROOT) in MANDARIN &&
                it.features?.contains(TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED) != true
        }
        // the default first: other apps speak with it
        return there.filterNot { it.isNetworkConnectionRequired }.ifEmpty { there }.sortedWith(compareBy({ !it.name.endsWith(DEFAULT) }, { it.name }))
    }

    private fun setTaiwan(e: TextToSpeech): Boolean = TAIWAN.any { e.setLanguage(it) >= TextToSpeech.LANG_COUNTRY_AVAILABLE }

    private fun names(e: TextToSpeech): List<String> = try {
        taiwanese(e).map { it.name }.ifEmpty { if (setTaiwan(e)) listOf("") else emptyList() }
    } catch (x: Exception) {
        Log.w(TAG, "phone voice", x)
        emptyList()
    }

    private fun speak(text: String, name: String, answer: (File?) -> Unit) {
        stop()
        withEngine { e ->
            if (e == null) return@withEngine answer(null)
            spoken = answer
            handler.postDelayed(tooSlow, LONGEST)
            try {
                val chosen = taiwanese(e).firstOrNull { it.name == name }
                val set = if (chosen != null) e.setVoice(chosen) == TextToSpeech.SUCCESS else name.isEmpty() && setTaiwan(e)
                if (!set || e.synthesizeToFile(text, Bundle(), file, "$count") != TextToSpeech.SUCCESS) finish(null)
            } catch (x: Exception) {
                Log.w(TAG, "phone voice", x)
                finish(null)
            }
        }
    }

    private fun play(made: File): Boolean {
        val p = MediaPlayer()
        player = p
        return try {
            p.setAudioAttributes(speaker.attributes)
            p.setDataSource(made.absolutePath)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) speaker.device?.let { p.setPreferredDevice(it) }
            p.setOnCompletionListener { stop() }
            p.setOnErrorListener { _, what, extra ->
                Log.w(TAG, "phone voice: player: $what $extra")
                stop()
                true
            }
            p.prepare()
            speaker.lowerOthers()
            p.start()
            true
        } catch (e: Exception) {
            Log.w(TAG, "phone voice", e)
            stop()
            false
        }
    }
}
