package com.ct921.topview

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin

/**
 * TOP: the stop-and-go reminders' sounds (lib/top/services/reminders.dart): two notes of the same height when the car
 * ahead moved off, three rising ones for the light. Also with topview behind another app (ReminderService.kt).
 *
 * An AudioTrack, on the phone's own speaker: herizon1054's opview found both on phones in cars. SoundPool said it played and
 * there was nothing to be heard on an OPPO, and a car's Bluetooth swallows the start of a short sound while it wakes up.
 */
class ReminderSound(context: Context) {
    companion object {
        private const val TAG = "topview"
        private const val RATE = 44100

        /** (Hz, ms, silence after it in ms) */
        private val NOTES = mapOf(
            "leadMoved" to listOf(Triple(1000.0, 140, 90), Triple(1000.0, 140, 0)),
            "greenLight" to listOf(Triple(880.0, 120, 30), Triple(1175.0, 120, 30), Triple(1568.0, 200, 0)),
        )

        private fun samples(ms: Int) = RATE * ms / 1000

        private fun pcm(notes: List<Triple<Double, Int, Int>>): ShortArray {
            val out = ShortArray(notes.sumOf { (_, ms, gap) -> samples(ms) + samples(gap) })
            val fade = samples(6).toDouble() // no clicks
            var at = 0
            for ((hz, ms, gap) in notes) {
                val n = samples(ms)
                for (i in 0 until n) {
                    val level = min(1.0, min(i / fade, (n - 1 - i) / fade))
                    out[at + i] = (sin(2 * PI * hz * i / RATE) * level * 0.85 * Short.MAX_VALUE).toInt().toShort()
                }
                at += n + samples(gap)
            }
            return out
        }
    }

    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()
    private var track: AudioTrack? = null
    private var focus: AudioFocusRequest? = null

    fun play(name: String) {
        val notes = NOTES[name] ?: return
        stop()
        try {
            val sound = pcm(notes)
            val t = AudioTrack.Builder()
                .setAudioAttributes(attributes)
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(RATE)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build()
                )
                .setTransferMode(AudioTrack.MODE_STATIC)
                .setBufferSizeInBytes(sound.size * 2)
                .build()
            track = t
            t.write(sound, 0, sound.size)
            audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
                .firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                ?.let { t.setPreferredDevice(it) }
            lowerOthers()
            t.play()
            handler.postDelayed({ stop() }, sound.size * 1000L / RATE + 500)
        } catch (e: Exception) {
            Log.w(TAG, "reminder sound", e)
            stop()
        }
    }

    fun stop() {
        handler.removeCallbacksAndMessages(null)
        track?.release()
        track = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus?.let { audio.abandonAudioFocusRequest(it) }
            focus = null
        }
    }

    /** music and the navigation's voice quieter meanwhile */
    private fun lowerOthers() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(attributes)
            .build()
        focus = request
        audio.requestAudioFocus(request)
    }
}
