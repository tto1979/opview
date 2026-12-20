package com.ct921.topview

import android.app.Activity
import android.content.Intent
import android.os.Bundle

/**
 * TOP: what another app shares with topview (Google Maps' Share: a place's name and its link), for the navigation
 * destination (lib/top/ui/share_destination.dart). No screen of its own: it hands the text to the topview already
 * open, or opens it, instead of a second topview in the sharing app's task (two would take the device's live view
 * from each other).
 */
class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val text = sharedText(intent)
        if (text != null) {
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(MainActivity.ACTION_SHARED_TEXT)
                    .putExtra(MainActivity.EXTRA_SHARED_TEXT, text)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            )
        }
        finish()
    }

    companion object {
        /** the shared text: Google Maps sends the name and the link as EXTRA_TEXT, some apps the name as EXTRA_SUBJECT */
        fun sharedText(intent: Intent?): String? {
            if (intent == null || intent.action != Intent.ACTION_SEND) return null
            val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim().orEmpty()
            val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim().orEmpty()
            val joined = if (subject.isNotEmpty() && !text.contains(subject)) "$subject\n$text" else text
            return joined.trim().takeIf { it.isNotEmpty() }
        }
    }
}
