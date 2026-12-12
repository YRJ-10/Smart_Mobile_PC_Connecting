package com.smartmpc.app

import android.app.DownloadManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

object TransferEventBus {
    var listener: ((Map<String, Any?>) -> Unit)? = null

    fun emit(event: Map<String, Any?>) {
        listener?.invoke(event)
    }
}

class FileTransferService : Service() {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var isForeground = false

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }

        ensureForeground("Menyiapkan transfer file...")

        when (intent.action) {
            ACTION_UPLOAD_BATCH -> {
                val baseUrl = intent.getStringExtra(EXTRA_BASE_URL).orEmpty()
                val deviceId = intent.getStringExtra(EXTRA_DEVICE_ID).orEmpty()
                val deviceToken = intent.getStringExtra(EXTRA_DEVICE_TOKEN).orEmpty()
                val uris = extractUris(intent)
                executor.execute {
                    try {
                        handleUploadBatch(baseUrl, deviceId, deviceToken, uris)
                    } finally {
                        mainHandler.post { stopSelf(startId) }
                    }
                }
            }

            ACTION_DOWNLOAD_BATCH -> {
                val baseUrl = intent.getStringExtra(EXTRA_BASE_URL).orEmpty()
                val deviceId = intent.getStringExtra(EXTRA_DEVICE_ID).orEmpty()
                val deviceToken = intent.getStringExtra(EXTRA_DEVICE_TOKEN).orEmpty()
                val batchId = intent.getStringExtra(EXTRA_BATCH_ID).orEmpty()
                val filesJson = intent.getStringExtra(EXTRA_FILES_JSON).orEmpty()
                executor.execute {
                    try {
                        handleDownloadBatch(baseUrl, deviceId, deviceToken, batchId, filesJson)
                    } finally {
                        mainHandler.post { stopSelf(startId) }
                    }
                }
            }

            else -> stopSelf(startId)
        }

        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        releaseLocks()
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun extractUris(intent: Intent): List<Uri> {
        val batchToken = intent.getStringExtra(EXTRA_BATCH_TOKEN).orEmpty()
        if (batchToken.isNotEmpty()) {
            val inMemory = pendingUploadBatches.remove(batchToken)
            if (!inMemory.isNullOrEmpty()) {
                return inMemory
            }
        }

        val list = mutableListOf<Uri>()
        val extraList = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(EXTRA_URIS, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra(EXTRA_URIS)
        }
        if (extraList != null) {
            list.addAll(extraList)
        }
        if (list.isEmpty()) {
            val clipData = intent.clipData
            if (clipData != null) {
                for (i in 0 until clipData.itemCount) {
                    clipData.getItemAt(i).uri?.let { list.add(it) }
                }
            }
        }
        return list.distinct()
    }

    private fun handleUploadBatch(
        baseUrl: String,
        deviceId: String,
        deviceToken: String,
        uris: List<Uri>,
    ) {
        if (uris.isEmpty()) {
            emitProgress(
                direction = "upload",
                active = false,
                index = 0,
                total = 0,
                filename = "",
                progress = 0.0,
                status = "Tidak ada file untuk dikirim",
                done = true,
            )
            return
        }

        if (baseUrl.isBlank() || deviceId.isBlank() || deviceToken.isBlank()) {
            val err = "HP belum ter-pair dengan PC"
            showToast(err)
            emitProgress(
                direction = "upload",
                active = false,
                index = 0,
                total = uris.size,
                filename = "",
                progress = 0.0,
                status = err,
                done = true,
                error = err,
            )
            return
        }

        val items = uris.map { uri ->
            UploadItem(
                uri = uri,
                name = queryFileName(uri),
                bytes = queryFileSize(uri),
            )
        }
        val knownSizes = items.all { it.bytes > 0 }
        val totalBatchBytes = if (knownSizes) items.sumOf { it.bytes } else 0L
        val totalFiles = items.size
        val batchId = UUID.randomUUID().toString()
        var uploadedBatchBytes = 0L
        var lastUiUpdateMs = 0L

        try {
            for ((idx, item) in items.withIndex()) {
                val index = idx + 1
                val pctBefore = computeBatchPercent(
                    index = index,
                    totalFiles = totalFiles,
                    bytesCompleted = uploadedBatchBytes,
                    currentBytes = 0L,
                    currentTotal = item.bytes,
                    totalBatchBytes = totalBatchBytes,
                    knownSizes = knownSizes,
                )
                val initialStatus = if (totalFiles > 1) {
                    "Mengirim $index/$totalFiles: ${item.name} ($pctBefore%)"
                } else {
                    "Mengirim ${item.name} ($pctBefore%)"
                }
                updateProgressNotification("Mengirim ke PC", initialStatus, pctBefore)
                emitProgress(
                    direction = "upload",
                    active = true,
                    index = index,
                    total = totalFiles,
                    filename = item.name,
                    progress = pctBefore / 100.0,
                    status = initialStatus,
                    done = false,
                )

                val encodedName = URLEncoder.encode(item.name, Charsets.UTF_8.name())
                val connection = URL("${baseUrl.trimEnd('/')}/api/files?filename=$encodedName")
                    .openConnection() as HttpURLConnection
                connection.requestMethod = "POST"
                connection.connectTimeout = 5000
                connection.readTimeout = 60000
                connection.doOutput = true
                connection.setChunkedStreamingMode(0)
                connection.setRequestProperty("Content-Type", "application/octet-stream")
                connection.setRequestProperty("X-Device-Id", deviceId)
                connection.setRequestProperty("X-Device-Token", deviceToken)
                connection.setRequestProperty("X-File-Size", item.bytes.toString())
                connection.setRequestProperty("X-Batch-Id", batchId)
                connection.setRequestProperty("X-Batch-Index", index.toString())
                connection.setRequestProperty("X-Batch-Total", totalFiles.toString())

                var fileUploaded = 0L
                contentResolver.openInputStream(item.uri)?.use { input ->
                    connection.outputStream.use { output ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            fileUploaded += read

                            val now = System.currentTimeMillis()
                            if (now - lastUiUpdateMs >= 180) {
                                lastUiUpdateMs = now
                                val pct = computeBatchPercent(
                                    index = index,
                                    totalFiles = totalFiles,
                                    bytesCompleted = uploadedBatchBytes,
                                    currentBytes = fileUploaded,
                                    currentTotal = item.bytes,
                                    totalBatchBytes = totalBatchBytes,
                                    knownSizes = knownSizes,
                                )
                                val msg = if (totalFiles > 1) {
                                    "Mengirim $index/$totalFiles: ${item.name} ($pct%)"
                                } else {
                                    "Mengirim ${item.name} ($pct%)"
                                }
                                updateProgressNotification("Mengirim ke PC", msg, pct)
                                emitProgress(
                                    direction = "upload",
                                    active = true,
                                    index = index,
                                    total = totalFiles,
                                    filename = item.name,
                                    progress = pct / 100.0,
                                    status = msg,
                                    done = false,
                                )
                            }
                        }
                    }
                } ?: throw IllegalStateException("Tidak dapat membaca ${item.name}")

                val responseCode = connection.responseCode
                val responseStream = if (responseCode in 200..299) connection.inputStream else connection.errorStream
                val responseText = responseStream?.bufferedReader()?.use { it.readText() }.orEmpty()
                if (responseCode !in 200..299) {
                    throw IllegalStateException("HTTP $responseCode pada ${item.name}")
                }
                val response = JSONObject(responseText)
                if (!response.optBoolean("ok", false)) {
                    throw IllegalStateException(response.optString("error", "Upload gagal"))
                }

                uploadedBatchBytes += if (item.bytes > 0) item.bytes else fileUploaded
            }

            val doneMsg = if (totalFiles > 1) {
                "$totalFiles file berhasil dikirim ke PC"
            } else {
                "${items.first().name} berhasil dikirim ke PC"
            }
            emitProgress(
                direction = "upload",
                active = false,
                index = totalFiles,
                total = totalFiles,
                filename = items.last().name,
                progress = 1.0,
                status = doneMsg,
                done = true,
            )
            postCompletionNotification("Smart MPC", doneMsg)
            showToast("✓ $doneMsg")
        } catch (err: Exception) {
            val errMsg = "Gagal kirim file: ${err.message ?: "unknown error"}"
            emitProgress(
                direction = "upload",
                active = false,
                index = 0,
                total = totalFiles,
                filename = "",
                progress = 0.0,
                status = errMsg,
                done = true,
                error = errMsg,
            )
            postCompletionNotification("Smart MPC - Upload Gagal", errMsg)
            showToast(errMsg)
        }
    }

    private fun handleDownloadBatch(
        baseUrl: String,
        deviceId: String,
        deviceToken: String,
        batchId: String,
        filesJson: String,
    ) {
        val array = runCatching { JSONArray(filesJson) }.getOrNull() ?: JSONArray()
        if (array.length() == 0) return

        val items = mutableListOf<DownloadItem>()
        for (i in 0 until array.length()) {
            val obj = array.optJSONObject(i) ?: continue
            val id = obj.optString("id").trim()
            val name = obj.optString("name", "smart-mpc-file").trim().ifBlank { "smart-mpc-file" }
            val bytes = obj.optLong("bytes", 0L)
            if (id.isNotEmpty()) items.add(DownloadItem(id, name, bytes))
        }
        if (items.isEmpty()) return

        val totalFiles = items.size
        val knownSizes = items.all { it.bytes > 0 }
        val totalBatchBytes = if (knownSizes) items.sumOf { it.bytes } else 0L
        var downloadedBatchBytes = 0L
        var lastUiUpdateMs = 0L

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val manager = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
            for ((idx, item) in items.withIndex()) {
                val safeName = sanitizeFilename(item.name)
                val url = "${baseUrl.trimEnd('/')}/api/direct-files/download?id=${URLEncoder.encode(item.id, Charsets.UTF_8.name())}"
                val request = DownloadManager.Request(Uri.parse(url))
                    .setTitle(safeName)
                    .setDescription("Smart MPC")
                    .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
                    .setDestinationInExternalPublicDir(Environment.DIRECTORY_DOWNLOADS, safeName)
                    .addRequestHeader("X-Device-Id", deviceId)
                    .addRequestHeader("X-Device-Token", deviceToken)
                manager.enqueue(request)
                val index = idx + 1
                val pct = ((index * 100) / totalFiles).coerceIn(0, 100)
                emitProgress(
                    direction = "download",
                    active = index < totalFiles,
                    index = index,
                    total = totalFiles,
                    filename = safeName,
                    progress = pct / 100.0,
                    status = "Mengunduh $index/$totalFiles: $safeName",
                    done = index >= totalFiles,
                )
            }
            showToast("✓ $totalFiles file masuk antrean Download")
            return
        }

        try {
            for ((idx, item) in items.withIndex()) {
                val index = idx + 1
                val safeName = sanitizeFilename(item.name)
                val pctBefore = computeBatchPercent(
                    index = index,
                    totalFiles = totalFiles,
                    bytesCompleted = downloadedBatchBytes,
                    currentBytes = 0L,
                    currentTotal = item.bytes,
                    totalBatchBytes = totalBatchBytes,
                    knownSizes = knownSizes,
                )
                val initStatus = if (totalFiles > 1) {
                    "Menerima $index/$totalFiles: $safeName ($pctBefore%)"
                } else {
                    "Menerima $safeName ($pctBefore%)"
                }
                updateProgressNotification("Menerima dari PC", initStatus, pctBefore)
                emitProgress(
                    direction = "download",
                    active = true,
                    index = index,
                    total = totalFiles,
                    filename = safeName,
                    progress = pctBefore / 100.0,
                    status = initStatus,
                    done = false,
                )

                val url = "${baseUrl.trimEnd('/')}/api/direct-files/download?id=${URLEncoder.encode(item.id, Charsets.UTF_8.name())}"
                val connection = URL(url).openConnection() as HttpURLConnection
                connection.requestMethod = "GET"
                connection.connectTimeout = 5000
                connection.readTimeout = 60000
                connection.setRequestProperty("X-Device-Id", deviceId)
                connection.setRequestProperty("X-Device-Token", deviceToken)

                val code = connection.responseCode
                if (code !in 200..299) {
                    throw IllegalStateException("HTTP $code saat unduh $safeName")
                }

                val expectedBytes = if (item.bytes > 0) item.bytes else connection.contentLengthLong
                var fileDownloaded = 0L
                saveToMediaStoreDownloads(safeName, connection.inputStream) { chunkBytes ->
                    fileDownloaded += chunkBytes
                    val now = System.currentTimeMillis()
                    if (now - lastUiUpdateMs >= 180) {
                        lastUiUpdateMs = now
                        val pct = computeBatchPercent(
                            index = index,
                            totalFiles = totalFiles,
                            bytesCompleted = downloadedBatchBytes,
                            currentBytes = fileDownloaded,
                            currentTotal = expectedBytes,
                            totalBatchBytes = totalBatchBytes,
                            knownSizes = knownSizes,
                        )
                        val msg = if (totalFiles > 1) {
                            "Menerima $index/$totalFiles: $safeName ($pct%)"
                        } else {
                            "Menerima $safeName ($pct%)"
                        }
                        updateProgressNotification("Menerima dari PC", msg, pct)
                        emitProgress(
                            direction = "download",
                            active = true,
                            index = index,
                            total = totalFiles,
                            filename = safeName,
                            progress = pct / 100.0,
                            status = msg,
                            done = false,
                        )
                    }
                }

                downloadedBatchBytes += if (item.bytes > 0) item.bytes else fileDownloaded
            }

            val doneMsg = if (totalFiles > 1) {
                "$totalFiles file disimpan di Downloads/Smart MPC"
            } else {
                "${sanitizeFilename(items.first().name)} disimpan di Downloads/Smart MPC"
            }
            emitProgress(
                direction = "download",
                active = false,
                index = totalFiles,
                total = totalFiles,
                filename = items.last().name,
                progress = 1.0,
                status = doneMsg,
                done = true,
            )
            postCompletionNotification("Smart MPC", doneMsg)
            showToast("✓ $doneMsg")
        } catch (err: Exception) {
            val errMsg = "Gagal terima file: ${err.message ?: "unknown error"}"
            emitProgress(
                direction = "download",
                active = false,
                index = 0,
                total = totalFiles,
                filename = "",
                progress = 0.0,
                status = errMsg,
                done = true,
                error = errMsg,
            )
            postCompletionNotification("Smart MPC - Gagal Terima File", errMsg)
            showToast(errMsg)
        }
    }

    private fun saveToMediaStoreDownloads(
        filename: String,
        inputStream: InputStream,
        onBytes: (Int) -> Unit,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw IllegalStateException("MediaStore.Downloads requires Android 10+")
        }
        val resolver = applicationContext.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
            put(MediaStore.MediaColumns.MIME_TYPE, "application/octet-stream")
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/Smart MPC")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val targetUri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Gagal membuat file di Downloads")

        try {
            inputStream.use { input ->
                resolver.openOutputStream(targetUri)?.use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        onBytes(read)
                    }
                } ?: throw IllegalStateException("Gagal membuka output file")
            }
            val doneValues = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(targetUri, doneValues, null, null)
        } catch (err: Exception) {
            resolver.delete(targetUri, null, null)
            throw err
        }
    }

    private fun computeBatchPercent(
        index: Int,
        totalFiles: Int,
        bytesCompleted: Long,
        currentBytes: Long,
        currentTotal: Long,
        totalBatchBytes: Long,
        knownSizes: Boolean,
    ): Int {
        if (totalFiles <= 0) return 0
        if (knownSizes && totalBatchBytes > 0) {
            return (((bytesCompleted + currentBytes) * 100L) / totalBatchBytes).toInt().coerceIn(0, 100)
        }
        val fileFraction = if (currentTotal > 0) {
            (currentBytes.toDouble() / currentTotal.toDouble()).coerceIn(0.0, 1.0)
        } else {
            0.0
        }
        return ((((index - 1) + fileFraction) / totalFiles.toDouble()) * 100.0).toInt().coerceIn(0, 100)
    }

    private fun queryFileName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) {
                    val name = cursor.getString(index)
                    if (!name.isNullOrBlank()) return name
                }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')?.ifBlank { null }
            ?: "upload-${System.currentTimeMillis()}"
    }

    private fun queryFileSize(uri: Uri): Long {
        contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index >= 0) return cursor.getLong(index)
            }
        }
        return -1L
    }

    private fun sanitizeFilename(name: String): String {
        return name.replace(Regex("""[\\/:*?"<>|]"""), "_").ifBlank { "smart-mpc-file" }
    }

    private fun emitProgress(
        direction: String,
        active: Boolean,
        index: Int,
        total: Int,
        filename: String,
        progress: Double,
        status: String,
        done: Boolean,
        error: String? = null,
    ) {
        mainHandler.post {
            TransferEventBus.emit(
                mapOf(
                    "direction" to direction,
                    "active" to active,
                    "index" to index,
                    "total" to total,
                    "filename" to filename,
                    "progress" to progress,
                    "status" to status,
                    "done" to done,
                    "error" to error,
                ),
            )
        }
    }

    private fun showToast(message: String) {
        mainHandler.post {
            Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT).show()
        }
    }

    private fun ensureForeground(text: String) {
        acquireLocks()
        val notification = buildNotification("Smart MPC Transfer", text, 0, indeterminate = true)
        if (!isForeground) {
            startForeground(NOTIFICATION_ID, notification)
            isForeground = true
        } else {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.notify(NOTIFICATION_ID, notification)
        }
    }

    private fun updateProgressNotification(title: String, text: String, percent: Int) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(NOTIFICATION_ID, buildNotification(title, text, percent, indeterminate = false))
    }

    private fun postCompletionNotification(title: String, text: String) {
        releaseLocks()
        if (isForeground) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
            isForeground = false
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(COMPLETION_NOTIFICATION_ID, buildCompletionNotification(title, text))
    }

    @Suppress("DEPRECATION")
    private fun acquireLocks() {
        if (wakeLock?.isHeld != true) {
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            wakeLock = powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "$packageName:file-transfer",
            ).apply {
                setReferenceCounted(false)
                acquire(30 * 60 * 1000L)
            }
        }
        if (wifiLock?.isHeld != true) {
            val wifiManager = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            } else {
                WifiManager.WIFI_MODE_FULL_HIGH_PERF
            }
            wifiLock = wifiManager.createWifiLock(mode, "$packageName:file-transfer").apply {
                setReferenceCounted(false)
                acquire()
            }
        }
    }

    private fun releaseLocks() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wifiLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        wifiLock = null
    }

    private fun buildNotification(
        title: String,
        text: String,
        percent: Int,
        indeterminate: Boolean,
    ): Notification {
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_smart_mpc)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(contentIntent)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setProgress(100, percent.coerceIn(0, 100), indeterminate)
            .build()
    }

    private fun buildCompletionNotification(title: String, text: String): Notification {
        val contentIntent = PendingIntent.getActivity(
            this,
            1,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_smart_mpc)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .build()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                NOTIFICATION_CHANNEL_ID,
                "Transfer File Smart MPC",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Progres kirim dan terima file antara HP dan PC"
                setShowBadge(false)
            },
        )
    }

    private data class UploadItem(val uri: Uri, val name: String, val bytes: Long)
    private data class DownloadItem(val id: String, val name: String, val bytes: Long)

    companion object {
        const val ACTION_UPLOAD_BATCH = "com.smartmpc.app.transfer.UPLOAD_BATCH"
        const val ACTION_DOWNLOAD_BATCH = "com.smartmpc.app.transfer.DOWNLOAD_BATCH"
        const val EXTRA_BASE_URL = "base_url"
        const val EXTRA_DEVICE_ID = "device_id"
        const val EXTRA_DEVICE_TOKEN = "device_token"
        const val EXTRA_URIS = "uris"
        const val EXTRA_BATCH_TOKEN = "batch_token"
        const val EXTRA_BATCH_ID = "batch_id"
        const val EXTRA_FILES_JSON = "files_json"

        private const val NOTIFICATION_CHANNEL_ID = "smart_mpc_transfer"
        private const val NOTIFICATION_ID = 7315
        private const val COMPLETION_NOTIFICATION_ID = 7316
        private const val MAX_INTENT_CLIP_URIS = 250
        private val pendingUploadBatches = ConcurrentHashMap<String, List<Uri>>()

        fun startUploadBatch(
            context: Context,
            baseUrl: String,
            deviceId: String,
            deviceToken: String,
            uris: List<Uri>,
        ) {
            if (uris.isEmpty()) return
            val distinctUris = uris.distinct()
            val batchToken = UUID.randomUUID().toString()
            pendingUploadBatches[batchToken] = distinctUris
            if (distinctUris.size > MAX_INTENT_CLIP_URIS) {
                for (uri in distinctUris) {
                    runCatching {
                        context.grantUriPermission(
                            context.packageName,
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION,
                        )
                    }
                }
            }
            val serviceIntent = Intent(context, FileTransferService::class.java).apply {
                action = ACTION_UPLOAD_BATCH
                putExtra(EXTRA_BASE_URL, baseUrl)
                putExtra(EXTRA_DEVICE_ID, deviceId)
                putExtra(EXTRA_DEVICE_TOKEN, deviceToken)
                putExtra(EXTRA_BATCH_TOKEN, batchToken)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                if (distinctUris.size <= MAX_INTENT_CLIP_URIS) {
                    val clip = ClipData.newRawUri("smart_mpc_files", distinctUris.first())
                    for (i in 1 until distinctUris.size) {
                        clip.addItem(ClipData.Item(distinctUris[i]))
                    }
                    clipData = clip
                }
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
        }

        fun startDownloadBatch(
            context: Context,
            baseUrl: String,
            deviceId: String,
            deviceToken: String,
            batchId: String,
            filesJson: String,
        ) {
            val serviceIntent = Intent(context, FileTransferService::class.java).apply {
                action = ACTION_DOWNLOAD_BATCH
                putExtra(EXTRA_BASE_URL, baseUrl)
                putExtra(EXTRA_DEVICE_ID, deviceId)
                putExtra(EXTRA_DEVICE_TOKEN, deviceToken)
                putExtra(EXTRA_BATCH_ID, batchId)
                putExtra(EXTRA_FILES_JSON, filesJson)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
        }
    }
}
