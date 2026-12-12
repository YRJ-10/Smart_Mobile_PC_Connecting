package com.smartmpc.app

import android.app.DownloadManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class MainActivity : FlutterActivity() {
    private val channelName = "smart_mpc/preferences"
    private val webRtcMediaChannelName = "smart_mpc/webrtc_media"
    private var channel: MethodChannel? = null
    private var webRtcMediaChannel: MethodChannel? = null
    private var webRtcMediaCommandListener: ((String) -> Unit)? = null
    private var pendingUpload: UploadConfig? = null
    private var latestDeepLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        latestDeepLink = deepLinkFrom(intent)
        super.onCreate(savedInstanceState)
        volumeControlStream = AudioManager.STREAM_MUSIC
        ShareEventBus.listener = { count ->
            runOnUiThread {
                channel?.invokeMethod("linksQueued", count)
            }
        }
        TransferEventBus.listener = { event ->
            runOnUiThread {
                channel?.invokeMethod("transferProgress", event)
            }
        }
    }

    override fun onDestroy() {
        ShareEventBus.listener = null
        TransferEventBus.listener = null
        super.onDestroy()
    }

    override fun getRenderMode(): RenderMode {
        return RenderMode.texture
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel?.setMethodCallHandler { call, result ->
                val prefs = getSharedPreferences("smart_mpc", MODE_PRIVATE)

                when (call.method) {
                    "loadConfig" -> {
                        result.success(
                            mapOf(
                                "baseUrl" to prefs.getString("baseUrl", ""),
                                "pairingToken" to prefs.getString("pairingToken", ""),
                                "deviceId" to prefs.getString("deviceId", ""),
                                "deviceToken" to prefs.getString("deviceToken", ""),
                                "pcId" to prefs.getString("pcId", ""),
                                "quickAction" to prefs.getString("quickAction", "send_file"),
                                "deviceName" to readableDeviceName()
                            )
                        )
                    }
                    "saveConfig" -> {
                        val args = call.arguments as Map<*, *>
                        prefs.edit()
                            .putString("baseUrl", args["baseUrl"] as? String ?: "")
                            .putString("pairingToken", args["pairingToken"] as? String ?: "")
                            .putString("deviceId", args["deviceId"] as? String ?: "")
                            .putString("deviceToken", args["deviceToken"] as? String ?: "")
                            .putString("pcId", args["pcId"] as? String ?: "")
                            .putString("quickAction", args["quickAction"] as? String ?: "send_file")
                            .apply()
                        result.success(true)
                    }
                    "clearConfig" -> {
                        prefs.edit().clear().apply()
                        result.success(true)
                    }
                    "pickAndUploadFiles" -> {
                        val args = call.arguments as Map<*, *>
                        pendingUpload = UploadConfig(
                            baseUrl = args["baseUrl"] as? String ?: "",
                            deviceId = args["deviceId"] as? String ?: "",
                            deviceToken = args["deviceToken"] as? String ?: "",
                        )
                        openFilePicker()
                        result.success(true)
                    }
                    "openUrl" -> {
                        val args = call.arguments as? Map<*, *>
                        val url = args?.get("url") as? String
                        if (!url.isNullOrBlank()) {
                            try {
                                val browserIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                                }
                                startActivity(browserIntent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("OPEN_FAILED", e.message, null)
                            }
                        } else {
                            result.success(false)
                        }
                    }
                    "downloadToDownloads" -> {
                        val args = call.arguments as Map<*, *>
                        val downloadId = downloadToDownloads(
                            url = args["url"] as? String ?: "",
                            filename = args["filename"] as? String ?: "smart-mpc-file",
                            deviceId = args["deviceId"] as? String ?: "",
                            deviceToken = args["deviceToken"] as? String ?: "",
                        )
                        result.success(downloadId)
                    }
                    "downloadDirectBatch" -> {
                        val args = call.arguments as Map<*, *>
                        val baseUrl = args["baseUrl"] as? String ?: ""
                        val deviceId = args["deviceId"] as? String ?: ""
                        val deviceToken = args["deviceToken"] as? String ?: ""
                        val batchId = args["batchId"] as? String ?: ""
                        val filesJson = args["filesJson"] as? String ?: "[]"
                        if (baseUrl.isBlank() || deviceId.isBlank() || deviceToken.isBlank()) {
                            result.error("MISSING_CONFIG", "Missing trusted PC config", null)
                        } else {
                            FileTransferService.startDownloadBatch(
                                context = applicationContext,
                                baseUrl = baseUrl,
                                deviceId = deviceId,
                                deviceToken = deviceToken,
                                batchId = batchId,
                                filesJson = filesJson,
                            )
                            result.success(true)
                        }
                    }
                    "consumeInitialDeepLink" -> {
                        val link = latestDeepLink ?: prefs.getString(NfcLaunchActivity.PREF_PENDING_DEEP_LINK, null)
                        latestDeepLink = null
                        if (link != null) {
                            prefs.edit().remove(NfcLaunchActivity.PREF_PENDING_DEEP_LINK).apply()
                        }
                        result.success(link)
                    }
                    "runTapAction" -> {
                        startActivity(Intent(this, NfcLaunchActivity::class.java))
                        result.success(true)
                    }
                    "startAudioReceiver" -> {
                        val args = call.arguments as Map<*, *>
                        val port = (args["port"] as? Number)?.toInt() ?: AUDIO_PORT
                        startAudioReceiver(port)
                        result.success(true)
                    }
                    "stopAudioReceiver" -> {
                        stopAudioReceiver()
                        result.success(true)
                    }
                    "getQueuedLinks" -> {
                        val currentQueue = prefs.getString("queued_links", "[]") ?: "[]"
                        try {
                            val array = org.json.JSONArray(currentQueue)
                            val list = mutableListOf<String>()
                            for (i in 0 until array.length()) {
                                list.add(array.getString(i))
                            }
                            result.success(list)
                        } catch (e: Exception) {
                            result.success(emptyList<String>())
                        }
                    }
                    "clearQueuedLinks" -> {
                        prefs.edit().remove("queued_links").apply()
                        result.success(true)
                    }
                    "getIncomingLinks" -> {
                        val raw = prefs.getString("incoming_links", "[]") ?: "[]"
                        result.success(raw)
                    }
                    "saveIncomingLinks" -> {
                        val raw = (call.arguments as? Map<*, *>)?.get("json") as? String ?: "[]"
                        prefs.edit().putString("incoming_links", raw).apply()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        webRtcMediaChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            webRtcMediaChannelName,
        )
        webRtcMediaChannel?.setMethodCallHandler { call, result ->
            val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any?>()
            when (call.method) {
                "start" -> {
                    startWebRtcMediaService(
                        title = args["title"] as? String ?: "PC Audio",
                        playing = args["playing"] as? Boolean ?: true,
                    )
                    result.success(true)
                }
                "update" -> {
                    updateWebRtcMediaService(
                        title = args["title"] as? String ?: "PC Audio",
                        playing = args["playing"] as? Boolean ?: true,
                    )
                    result.success(true)
                }
                "stop" -> {
                    stopWebRtcMediaService()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        val commandListener: (String) -> Unit = { command ->
            runOnUiThread {
                webRtcMediaChannel?.invokeMethod("command", command)
            }
        }
        webRtcMediaCommandListener = commandListener
        WebRtcMediaCommandBridge.setListener(commandListener)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        webRtcMediaCommandListener?.let(WebRtcMediaCommandBridge::clearListener)
        webRtcMediaCommandListener = null
        webRtcMediaChannel?.setMethodCallHandler(null)
        webRtcMediaChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        val link = deepLinkFrom(intent) ?: return
        latestDeepLink = link
        channel?.invokeMethod("deepLink", link)
    }

    private fun deepLinkFrom(intent: Intent?): String? {
        return intent?.getStringExtra(NfcLaunchActivity.EXTRA_DEEP_LINK) ?: intent?.dataString
    }

    private fun readableDeviceName(): String {
        val manufacturer = Build.MANUFACTURER.trim()
        val model = Build.MODEL.trim()
        return if (model.lowercase().startsWith(manufacturer.lowercase())) {
            model
        } else {
            "$manufacturer $model"
        }
    }

    private fun openFilePicker() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startActivityForResult(intent, REQUEST_PICK_FILES)
    }

    @Deprecated("Deprecated in Android API, still fine for this simple bridge.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_PICK_FILES) return

        val config = pendingUpload
        pendingUpload = null

        if (resultCode != RESULT_OK || data == null || config == null) {
            channel?.invokeMethod("nativeStatus", "File selection cancelled")
            return
        }

        val uris = selectedUris(data)
        if (uris.isEmpty()) {
            channel?.invokeMethod("nativeStatus", "No file selected")
            return
        }

        if (config.baseUrl.isBlank() || config.deviceId.isBlank() || config.deviceToken.isBlank()) {
            channel?.invokeMethod("nativeStatus", "File upload failed: Missing trusted PC config")
            return
        }

        FileTransferService.startUploadBatch(
            context = applicationContext,
            baseUrl = config.baseUrl,
            deviceId = config.deviceId,
            deviceToken = config.deviceToken,
            uris = uris,
        )
    }

    private fun selectedUris(data: Intent): List<Uri> {
        val uris = mutableListOf<Uri>()
        val clipData = data.clipData
        if (clipData != null) {
            for (index in 0 until clipData.itemCount) {
                clipData.getItemAt(index).uri?.let { uris.add(it) }
            }
        } else {
            data.data?.let { uris.add(it) }
        }
        return uris
    }

    private fun downloadToDownloads(
        url: String,
        filename: String,
        deviceId: String,
        deviceToken: String,
    ): Long {
        if (url.isBlank()) throw IllegalArgumentException("Missing download URL")
        if (deviceId.isBlank() || deviceToken.isBlank()) throw IllegalArgumentException("Missing device auth")

        val safeName = filename
            .replace(Regex("""[\\/:*?"<>|]"""), "_")
            .ifBlank { "smart-mpc-file" }
        val request = DownloadManager.Request(Uri.parse(url))
            .setTitle(safeName)
            .setDescription("Smart MPC")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, safeName)
            .addRequestHeader("X-Device-Id", deviceId)
            .addRequestHeader("X-Device-Token", deviceToken)

        val manager = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
        return manager.enqueue(request)
    }

    private fun startAudioReceiver(port: Int) {
        val intent = Intent(this, AudioReceiverService::class.java).apply {
            action = AudioReceiverService.ACTION_START
            putExtra(AudioReceiverService.EXTRA_PORT, port)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun stopAudioReceiver() {
        val intent = Intent(this, AudioReceiverService::class.java).apply {
            action = AudioReceiverService.ACTION_STOP
        }
        startService(intent)
    }

    private fun startWebRtcMediaService(title: String, playing: Boolean) {
        val intent = Intent(this, WebRtcMediaService::class.java).apply {
            action = WebRtcMediaService.ACTION_START
            putExtra(WebRtcMediaService.EXTRA_TITLE, title)
            putExtra(WebRtcMediaService.EXTRA_PLAYING, playing)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    private fun updateWebRtcMediaService(title: String, playing: Boolean) {
        startService(
            Intent(this, WebRtcMediaService::class.java).apply {
                action = WebRtcMediaService.ACTION_UPDATE
                putExtra(WebRtcMediaService.EXTRA_TITLE, title)
                putExtra(WebRtcMediaService.EXTRA_PLAYING, playing)
            },
        )
    }

    private fun stopWebRtcMediaService() {
        stopService(Intent(this, WebRtcMediaService::class.java))
    }

    private data class UploadConfig(
        val baseUrl: String,
        val deviceId: String,
        val deviceToken: String,
    )

    companion object {
        private const val REQUEST_PICK_FILES = 7291
        private const val AUDIO_PORT = 8081
    }
}
