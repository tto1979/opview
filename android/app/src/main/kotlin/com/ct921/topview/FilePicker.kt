package com.ct921.topview

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

/**
 * TOP: a photo of the car, or a file to be sent to the device, picked in the system's own picker (lib/top/services/phone_files.dart). It gives
 * the app that one file and needs no permission for the others. Copied into the cache: the app reads it from there, and deletes it.
 */
class FilePicker(private val activity: Activity) {
    companion object {
        const val REQUEST = 2
        private const val FOLDER = "picked"
        private const val SPARE = 256L * 1024 * 1024 // bytes that stay free on the phone
    }

    private var asked: MethodChannel.Result? = null // the app waits for the answer
    private var largest = Long.MAX_VALUE // bytes

    /**
     * [types]: the files that can be picked, the others are gray. [largest]: bytes, more aren't read. Null: as many as there's room for.
     * [folder]: opened there, or where it was last without it
     */
    fun pick(types: List<String>, largest: Long?, folder: Uri?, result: MethodChannel.Result) {
        answer { it.success(null) } // the picker before went away without one
        asked = result
        this.largest = largest ?: Long.MAX_VALUE
        val intents = listOfNotNull(
            // the system's own: other apps, that GET_CONTENT may bring up, don't open where they're told to
            folder?.let { Intent(Intent.ACTION_OPEN_DOCUMENT).putExtra(DocumentsContract.EXTRA_INITIAL_URI, it) },
            Intent(Intent.ACTION_GET_CONTENT),
        )
        var none: ActivityNotFoundException? = null
        for (intent in intents) {
            intent.setType(types.singleOrNull() ?: "*/*").addCategory(Intent.CATEGORY_OPENABLE)
            if (types.size > 1) intent.putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
            try {
                activity.startActivityForResult(intent, REQUEST)
                return
            } catch (e: ActivityNotFoundException) {
                none = e
            }
        }
        answer { it.error("picker", none?.message, null) }
    }

    fun onResult(resultCode: Int, data: Intent?) {
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            answer { it.success(null) }
            return
        }
        val largest = this.largest
        // it can be big, or still in the cloud: not on the UI thread
        Thread {
            try {
                val picked = copy(uri, largest)
                activity.runOnUiThread { answer { it.success(picked) } }
            } catch (e: Exception) {
                activity.runOnUiThread { answer { it.error("read", e.message, null) } }
            }
        }.start()
    }

    private fun answer(how: (MethodChannel.Result) -> Unit) {
        val result = asked ?: return
        asked = null
        how(result)
    }

    private fun copy(uri: Uri, largest: Long): Map<String, String> {
        var name = ""
        activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) name = c.getString(0)
        }
        val folder = File(activity.cacheDir, FOLDER)
        folder.deleteRecursively() // the one before, if the app was closed meanwhile
        folder.mkdirs()
        val file = File.createTempFile("file", null, folder) // the name is the other app's: not a path here
        try {
            val input = activity.contentResolver.openInputStream(uri) ?: throw IOException("can't read it")
            input.use { i ->
                file.outputStream().use { o ->
                    val buffer = ByteArray(256 * 1024)
                    var copied = 0L
                    while (true) {
                        val read = i.read(buffer)
                        if (read < 0) break
                        copied += read
                        if (copied > largest) throw IOException("too big")
                        if (activity.cacheDir.usableSpace - read < SPARE) throw IOException("no room for it")
                        o.write(buffer, 0, read)
                    }
                }
            }
        } catch (e: Exception) {
            file.delete()
            throw e
        }
        return mapOf("path" to file.absolutePath, "name" to name)
    }
}
