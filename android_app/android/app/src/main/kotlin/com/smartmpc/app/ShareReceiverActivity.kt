package com.smartmpc.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import kotlin.concurrent.thread

class ShareReceiverActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        when (intent?.action) {
            Intent.ACTION_SEND -> {
                val streamUri = singleStreamUri(intent)
                if (streamUri != null) {
                    sendSharedFiles(listOf(streamUri))
                } else {
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (!text.isNullOrBlank()) {
                        sendOrQueueSharedText(text)
                    } else {
                        showToast("Tidak ada data yang dapat dikirim")
                    }
                }
            }

            Intent.ACTION_SEND_MULTIPLE -> {
                val uris = multipleStreamUris(intent)
                if (uris.isNotEmpty()) {
                    sendSharedFiles(uris)
                } else {
                    showToast("Tidak ada file yang dapat dikirim")
                }
            }
        }

        // Finish immediately so the user stays in the current app
        finish()
    }

    private fun singleStreamUri(intent: Intent): Uri? {
        val extra = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
        if (extra != null) return extra
        val clip = intent.clipData
        if (clip != null && clip.itemCount > 0) {
            return clip.getItemAt(0).uri
        }
        return null
    }

    private fun multipleStreamUris(intent: Intent): List<Uri> {
        val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }?.filterNotNull().orEmpty()
        if (list.isNotEmpty()) return list.distinct()

        val clip = intent.clipData ?: return emptyList()
        val fromClip = mutableListOf<Uri>()
        for (i in 0 until clip.itemCount) {
            clip.getItemAt(i).uri?.let { fromClip.add(it) }
        }
        return fromClip.distinct()
    }

    private fun sendSharedFiles(uris: List<Uri>) {
        val prefs = getSharedPreferences("smart_mpc", MODE_PRIVATE)
        val baseUrl = prefs.getString("baseUrl", "") ?: ""
        val deviceId = prefs.getString("deviceId", "") ?: ""
        val deviceToken = prefs.getString("deviceToken", "") ?: ""

        if (baseUrl.isBlank() || deviceId.isBlank() || deviceToken.isBlank()) {
            showToast("Pair HP dengan PC di Smart MPC terlebih dahulu")
            return
        }

        showToast(
            if (uris.size > 1) "Mengirim ${uris.size} file ke PC..." else "Mengirim file ke PC..."
        )
        FileTransferService.startUploadBatch(
            context = applicationContext,
            baseUrl = baseUrl,
            deviceId = deviceId,
            deviceToken = deviceToken,
            uris = uris,
        )
    }

    private fun sendOrQueueSharedText(text: String) {
        val prefs = getSharedPreferences("smart_mpc", MODE_PRIVATE)
        val baseUrl = prefs.getString("baseUrl", "") ?: ""
        val deviceId = prefs.getString("deviceId", "") ?: ""
        val deviceToken = prefs.getString("deviceToken", "") ?: ""

        thread {
            var sentLocally = false
            if (baseUrl.isNotBlank() && deviceId.isNotBlank() && deviceToken.isNotBlank()) {
                try {
                    val connection = URL("${baseUrl.trimEnd('/')}/api/links")
                        .openConnection() as HttpURLConnection
                    connection.requestMethod = "POST"
                    connection.connectTimeout = 2000
                    connection.readTimeout = 3000
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/json")
                    connection.setRequestProperty("X-Device-Id", deviceId)
                    connection.setRequestProperty("X-Device-Token", deviceToken)

                    val body = JSONObject().put("links", JSONArray().put(text)).toString()
                    connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }

                    val responseCode = connection.responseCode
                    if (responseCode in 200..299) {
                        sentLocally = true
                        showToast("✓ Tautan/teks berhasil dikirim ke PC")
                    }
                } catch (_: Exception) {
                    sentLocally = false
                }
            }

            if (!sentLocally) {
                queueSharedText(text)
            }
        }
    }

    private fun queueSharedText(text: String) {
        val pushedToCloud = try {
            pushToFirestoreQueue(text)
        } catch (e: Exception) {
            e.printStackTrace()
            false
        }

        if (pushedToCloud) {
            showToast("✓ Tautan/teks berhasil dikirim ke PC")
            return
        }

        val prefs = getSharedPreferences("smart_mpc", MODE_PRIVATE)
        val currentQueue = prefs.getString("queued_links", "[]") ?: "[]"
        try {
            val array = JSONArray(currentQueue)
            array.put(text)
            prefs.edit().putString("queued_links", array.toString()).apply()

            showToast("Link disimpan di antrean HP (offline)")
            ShareEventBus.notifyLinksQueued(array.length())
        } catch (e: Exception) {
            e.printStackTrace()
            showToast("Gagal menyimpan link")
        }
    }

    private fun showToast(message: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()
        }
    }

    private fun pushToFirestoreQueue(text: String): Boolean {
        val resId = resources.getIdentifier("project_id", "string", packageName)
        val projectId = if (resId != 0) getString(resId) else "otomatis100"
        val firestoreUrl = "https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)/documents/smart_mpc_queue"

        val connection = URL(firestoreUrl).openConnection() as HttpURLConnection
        connection.requestMethod = "POST"
        connection.connectTimeout = 4000
        connection.readTimeout = 4000
        connection.doOutput = true
        connection.setRequestProperty("Content-Type", "application/json; charset=UTF-8")

        val fields = JSONObject().apply {
            put("type", JSONObject().put("stringValue", "link"))
            put("content", JSONObject().put("stringValue", text))
            put("autoLaunch", JSONObject().put("booleanValue", false))
            put("createdAt", JSONObject().put("integerValue", System.currentTimeMillis().toString()))
        }
        val payload = JSONObject().put("fields", fields).toString()
        connection.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }

        val responseCode = connection.responseCode
        return responseCode in 200..299
    }
}
