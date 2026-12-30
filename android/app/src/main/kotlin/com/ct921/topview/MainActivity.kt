package com.ct921.topview

import android.Manifest
import android.app.DownloadManager
import android.content.ContentValues
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.view.WindowManager
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.ct921.topview/wake_lock"
    private val DOWNLOAD_CHANNEL = "com.ct921.topview/download"
    private val DOWNLOAD_FOLDER = "topview"
    private val SHARE_CHANNEL = "com.ct921.topview/share"
    private val ORIENTATION_CHANNEL = "com.ct921.topview/orientation"
    private val REMINDER_CHANNEL = "com.ct921.topview/reminders"
    private val LINK_CHANNEL = "com.ct921.topview/link"
    private val VOICE_CHANNEL = "com.ct921.topview/voice"
    private val FILES_CHANNEL = "com.ct921.topview/files"

    companion object {
        /** TOP: ShareActivity's hand-over of a shared text (a place for the navigation destination) */
        const val ACTION_SHARED_TEXT = "com.ct921.topview.SHARED_TEXT"

        /** the text itself: not in the intent, which any other app can send here as well (the launcher needs this activity open to all) */
        var sharedText: String? = null

        private const val ASK_NOTIFICATION = 1
    }

    // TOP: the reminders. backgroundTexts: the app stays connected when it's left (its notification's texts)
    private var reminderChannel: MethodChannel? = null
    private val reminderSound by lazy { ReminderSound(this) }
    private var reminderVoice: ReminderVoice? = null
    private var backgroundTexts: Map<String, String>? = null
    private var notificationAsked: MethodChannel.Result? = null // the app waits for the answer
    private var phoneVoice: PhoneVoice? = null // while the page that uses it is open
    private val filePicker by lazy { FilePicker(this) }

    private var shareChannel: MethodChannel? = null
    private var pendingShare: String? = null  // the share topview was opened with, until the app asks for it

    /** the share this intent is for, once: not again when the activity comes back with it */
    private fun takeShare(intent: Intent?): String? {
        if (intent == null || intent.action != ACTION_SHARED_TEXT) return null
        intent.action = null
        val text = sharedText
        sharedText = null
        return text?.takeIf { it.isNotBlank() }
    }

    /**
     * TOP: puts a file the app downloaded (into its cache) into Download/topview, or [folder] in it, returns where it went.
     * The app downloads itself rather than through the system's download manager, which runs in another process
     * on its own network choice and stalled on the device's LAN address while the app reached it fine.
     */
    private fun saveToDownloads(file: File, name: String, folder: String?): String {
        val into = pathOf(folder)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/$into")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("can't create $name in Downloads")
            try {
                val out = contentResolver.openOutputStream(uri) ?: throw IOException("can't write $name")
                out.use { o -> file.inputStream().use { it.copyTo(o) } }
            } catch (e: Exception) {
                contentResolver.delete(uri, null, null)
                throw e
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            // the name it got (a file with the same name already there: "name (1)")
            var saved = name
            contentResolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) saved = c.getString(0) ?: name
            }
            return "${Environment.DIRECTORY_DOWNLOADS}/$into/$saved"
        }
        // before Android 10 the public Downloads folder needs a storage permission: the app's own
        val dir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir, into)
        dir.mkdirs()
        val dest = File(dir, name)
        file.copyTo(dest, overwrite = true)
        return dest.absolutePath
    }

    private fun pathOf(folder: String?) = if (folder != null) "$DOWNLOAD_FOLDER/$folder" else DOWNLOAD_FOLDER

    /**
     * TOP: the folder of saveToDownloads, for the system's picker to open in. While there's no [folder] in topview's, that one: what was saved
     * before is there. Without that either it opens as ever. Null before Android 8
     */
    private fun savedFolder(folder: String?): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val parent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) "" else "Android/data/$packageName/files/"
        val path = pathOf(folder?.takeIf { isSavedIn(it) })
        return DocumentsContract.buildDocumentUri(
            "com.android.externalstorage.documents", "primary:$parent${Environment.DIRECTORY_DOWNLOADS}/$path")
    }

    /** whether there's a [folder] in topview's. An app may not be shown a public folder itself, but always knows its own files */
    @Suppress("DEPRECATION")
    private fun isSavedIn(folder: String): Boolean {
        val path = pathOf(folder)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), path).isDirectory
        if (File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), path).isDirectory) return true
        return try {
            contentResolver.query(MediaStore.Downloads.EXTERNAL_CONTENT_URI, arrayOf(MediaStore.Downloads._ID),
                "${MediaStore.Downloads.RELATIVE_PATH} = ?", arrayOf("${Environment.DIRECTORY_DOWNLOADS}/$path/"), null)
                ?.use { it.moveToFirst() } ?: false
        } catch (e: Exception) {
            false // the picker opens all the same
        }
    }

    /** TOP: what the phone calls files with [extension]: by its own list, which knows no json before Android 10; other apps may know more */
    private fun typesOf(extension: String): List<String> {
        val own = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension) ?: "application/octet-stream"
        return listOfNotNull(own, if (extension == "json") "application/json" else null).distinct()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // before the engine starts the app, which asks for it (initialShare); a restored activity's was handled
        if (savedInstanceState == null) pendingShare = takeShare(intent)
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val text = takeShare(intent) ?: return
        val channel = shareChannel
        if (channel != null) channel.invokeMethod("shared", text) else pendingShare = text
    }

    /** still on the screen here: from Android 12 on a service in the foreground can't be started any later */
    override fun onPause() {
        super.onPause()
        val texts = backgroundTexts
        // not without its notification: nobody would see that it runs, nor could stop it
        if (texts != null && !isFinishing && !(ReminderService.isSeen(this) && ReminderService.start(this, texts))) backgroundEnded()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == ASK_NOTIFICATION) answerNotificationAsked()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == FilePicker.REQUEST) filePicker.onResult(resultCode, data)
    }

    private fun answerNotificationAsked() {
        val asked = notificationAsked ?: return
        notificationAsked = null
        asked.success(ReminderService.isSeen(this))
    }

    private fun openNotificationSettings() {
        val app = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
        }
        try {
            startActivity(app)
        } catch (e: Exception) {
            // a phone without that screen
        }
    }

    override fun onResume() {
        super.onResume()
        ReminderService.stop()
    }

    override fun onDestroy() {
        ReminderService.onEnded = null
        ReminderService.stop()
        reminderSound.stop()
        reminderVoice?.close()
        reminderVoice = null
        notificationAsked = null
        phoneVoice?.close()
        phoneVoice = null
        super.onDestroy()
    }

    private fun backgroundEnded() {
        reminderChannel?.invokeMethod("stopped", null)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // TOP: live view on the phone sharing its hotspot with the device (HotspotNetwork.kt)
        HotspotNetwork.install()
        // TOP: places shared from Google Maps (ShareActivity, lib/top/services/share_receiver.dart)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "initialShare") {
                    result.success(pendingShare)
                    pendingShare = null
                } else {
                    result.notImplemented()
                }
            }
        }
        // TOP: the reminders' sound and voice, and behind another app (lib/top/services/reminders.dart)
        ReminderService.onEnded = ::backgroundEnded
        reminderChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, REMINDER_CHANNEL).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        reminderSound.play(call.arguments as? String ?: "")
                        result.success(null)
                    }
                    "speak" -> {
                        val voice = reminderVoice ?: ReminderVoice(this).also { reminderVoice = it }
                        voice.speak(
                            call.argument<String>("text") ?: "",
                            chinese = call.argument<Boolean>("chinese") == true,
                            online = call.argument<Boolean>("online") == true,
                        ) {
                            result.success(
                                when (it) {
                                    ReminderVoice.Answer.ONLY_ONLINE -> "online"
                                    ReminderVoice.Answer.NO_VOICE -> "missing"
                                    ReminderVoice.Answer.ONLINE_FAILED -> "failed"
                                    else -> it == ReminderVoice.Answer.HEARD
                                }
                            )
                        }
                    }
                    "background" -> {
                        if (call.argument<Boolean>("on") == true) {
                            backgroundTexts = listOf("channel", "title", "text", "stop").associateWith { call.argument<String>(it) ?: "" }
                        } else {
                            backgroundTexts = null
                            ReminderService.stop()
                        }
                        result.success(null)
                    }
                    // both: whether the notification of what runs behind another app is seen
                    "canNotify" -> result.success(ReminderService.isSeen(this))
                    "askNotification" -> {
                        val permission = Manifest.permission.POST_NOTIFICATIONS
                        answerNotificationAsked() // one that's still open
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && checkSelfPermission(permission) != PackageManager.PERMISSION_GRANTED) {
                            notificationAsked = result
                            requestPermissions(arrayOf(permission), ASK_NOTIFICATION)
                        } else {
                            result.success(ReminderService.isSeen(this))
                        }
                    }
                    "notificationSettings" -> {
                        openNotificationSettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        // TOP: the phone's voice for the device (lib/top/services/phone_voice.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CHANNEL).setMethodCallHandler { call, result ->
            fun voice() = phoneVoice ?: PhoneVoice(this).also { phoneVoice = it }
            val text = call.argument<String>("text") ?: ""
            val name = call.argument<String>("voice") ?: ""
            when (call.method) {
                "voices" -> voice().voices { result.success(it) }
                "synthesize" -> voice().synthesize(text, name) { result.success(it) }
                "listen" -> voice().listen(text, name) { result.success(it) }
                "getVoices" -> result.success(voice().getVoices(this))
                "close" -> {
                    phoneVoice?.close()
                    phoneVoice = null
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        // TOP: drive downloads (lib/top/services/downloader.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DOWNLOAD_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "cacheDir" -> result.success(cacheDir.absolutePath)
                "freeSpace" -> result.success(StatFs(cacheDir.absolutePath).availableBytes)
                "saveToDownloads" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null || name == null) {
                        result.error("args", "path and name are required", null)
                    } else {
                        // copying tens of MB: not on the UI thread
                        Thread {
                            try {
                                val where = saveToDownloads(File(path), name, call.argument<String>("folder"))
                                runOnUiThread { result.success(where) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("save", e.message, null) }
                            }
                        }.start()
                    }
                }
                "openDownloads" -> {
                    try {
                        startActivity(Intent(DownloadManager.ACTION_VIEW_DOWNLOADS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("open", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // TOP: a photo or a file from this phone, and where the app keeps the photo (lib/top/services/phone_files.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FILES_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "filesDir" -> result.success(filesDir.absolutePath)
                "model" -> result.success(Build.MODEL)
                "pick" -> {
                    val saved = call.argument<String>("saved") // the extension of what topview saved
                    filePicker.pick(if (saved != null) typesOf(saved) else listOf(call.argument<String>("type") ?: "*/*"),
                        call.argument<Number>("largest")?.toLong(), if (saved != null) savedFolder(call.argument<String>("folder")) else null, result)
                }
                else -> result.notImplemented()
            }
        }
        // TOP: a page or a download in the phone's browser (lib/top/services/links.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LINK_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "open") {
                val opened = try {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.arguments as? String ?: "")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    true
                } catch (e: Exception) {
                    false // no browser
                }
                result.success(opened)
            } else {
                result.notImplemented()
            }
        }
        // TOP: drives & settings turn upright with the phone by the sensor, also with auto-rotate off (SystemChrome's
        // choices follow auto-rotate: the page stood upright in a landscape phone holder). Back to the live view, the app
        // sets landscape again with SystemChrome (lib/top/ui/orientation.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ORIENTATION_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "sensor") {
                requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "setKeepScreenOn") {
                val enabled = call.arguments as? Boolean ?: true
                if (enabled) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }
}
