package xdc.sohoad.xx.qingyu.download

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.IBinder
import android.provider.MediaStore
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import org.json.JSONArray
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

/**
 * 下载前台服务：逐个下载所选清晰度/音频/图集图片到 系统Download/QingYu/{video,audio,image}。
 * - 每个文件一条分组子通知（带进度），另有一条可展开的汇总通知（InboxStyle 列出每个文件）；
 * - 下载完成后子通知可点击 → 系统应用选择器（按 MIME）；汇总通知汇总整体进度；
 * - 进度通过 [onEvent] 回传 Flutter（taskId/进度/状态）。
 */
class DownloadService : Service() {

    companion object {
        const val GROUP = "qingyu_downloads"
        const val SUMMARY_ID = 9000
        const val BASE_ID = 9100
        const val CHANNEL_ID = "qingyu_download"
        const val EXTRA_ITEMS = "items"
        const val EXTRA_TITLE = "title"
        const val EXTRA_TASK = "task"

        @Volatile var onEvent: ((Map<String, Any?>) -> Unit)? = null

        fun start(ctx: Context, itemsJson: String, title: String, taskId: String) {
            val i = Intent(ctx, DownloadService::class.java)
                .putExtra(EXTRA_ITEMS, itemsJson)
                .putExtra(EXTRA_TITLE, title)
                .putExtra(EXTRA_TASK, taskId)
            ContextCompat.startForegroundService(ctx, i)
        }
    }

    private val logTag = "qingyuDownload"
    private fun log(msg: String) = android.util.Log.i(logTag, msg)

    private class Item(
        val url: String,
        val name: String,
        val subdir: String,
        val mime: String,
    )

    private class State(var state: String = "pending", var pct: Int = 0, var done: Long = 0, var total: Long = -1) {
        var uri: Uri? = null
    }

    private var worker: Thread? = null
    @Volatile private var cancelled = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val itemsJson = intent?.getStringExtra(EXTRA_ITEMS) ?: "[]"
        val title = intent?.getStringExtra(EXTRA_TITLE) ?: "轻遇下载"
        val taskId = intent?.getStringExtra(EXTRA_TASK) ?: ""
        val items = try { parseItems(itemsJson) } catch (_: Throwable) { emptyList() }
        ensureChannel()
        // 必须在 5s 内进入前台，先用一条准备中通知占位。
        val placeholder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title)
            .setContentText("准备下载 " + items.size + " 个文件…")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setGroup(GROUP)
            .setGroupSummary(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
        startForeground(SUMMARY_ID, placeholder)
        if (items.isEmpty()) {
            stopSelf(); return START_NOT_STICKY
        }
        if (worker?.isAlive == true) {
            log("already running, ignore new task")
            return START_NOT_STICKY
        }
        cancelled = false
        worker = Thread { run(items, title, taskId) }.also { it.start() }
        return START_NOT_STICKY
    }

    private fun parseItems(json: String): List<Item> {
        val arr = JSONArray(json)
        val out = ArrayList<Item>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val url = o.optString("url", "")
            val name = o.optString("name", "")
            val subdir = o.optString("subdir", "image")
            val mime = o.optString("mime", "application/octet-stream")
            if (url.isNotEmpty() && name.isNotEmpty()) out.add(Item(url, name, subdir, mime))
        }
        return out
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return
        val ch = NotificationChannel(CHANNEL_ID, "下载", NotificationManager.IMPORTANCE_LOW)
        ch.description = "轻遇文件下载进度"
        ch.setShowBadge(false)
        nm.createNotificationChannel(ch)
    }

    private fun nm() = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    private fun buildSummary(title: String, lines: List<String>, pct: Int?, ongoing: Boolean, doneText: String): Notification {
        val style = NotificationCompat.InboxStyle()
        style.setBigContentTitle(title)
        for (l in lines.take(6)) style.addLine(l)
        if (lines.size > 6) style.setSummaryText("… 共 " + lines.size + " 项")
        val open = PendingIntent.getActivity(
            this, 9000,
            Intent(this, Class.forName("xdc.sohoad.xx.qingyu.MainActivity")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val b = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(
                if (ongoing) android.R.drawable.stat_sys_download else android.R.drawable.stat_sys_download_done,
            )
            .setContentTitle(title)
            .setContentText(doneText)
            .setStyle(style)
            .setGroup(GROUP)
            .setGroupSummary(true)
            .setOnlyAlertOnce(ongoing)
            .setOngoing(ongoing)
            .setAutoCancel(!ongoing)
            .setContentIntent(open)
            .setPriority(NotificationCompat.PRIORITY_LOW)
        if (pct != null) b.setProgress(100, pct.coerceIn(0, 100), false)
        return b.build()
    }

    private fun buildChild(item: Item, st: State, ongoing: Boolean, text: String): Notification {
        val b = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(
                if (ongoing) android.R.drawable.stat_sys_download else android.R.drawable.stat_sys_download_done,
            )
            .setContentTitle(item.name)
            .setContentText(text)
            .setGroup(GROUP)
            .setOnlyAlertOnce(true)
            .setOngoing(ongoing)
            .setAutoCancel(!ongoing)
            .setPriority(NotificationCompat.PRIORITY_LOW)
        if (ongoing) {
            b.setProgress(100, st.pct.coerceIn(0, 100), st.total <= 0)
        } else {
            b.setProgress(0, 0, false)
        }
        val u = st.uri
        if (u != null && !ongoing) {
            val view = Intent(Intent.ACTION_VIEW)
                .setDataAndType(u, item.mime)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            val chooser = Intent.createChooser(view, "打开方式")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            val pi = PendingIntent.getActivity(
                this, 9100 + (item.name.hashCode() and 0xFF),
                chooser,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            b.setContentIntent(pi)
        }
        return b.build()
    }

    private fun emit(map: Map<String, Any?>) {
        val cb = onEvent ?: return
        try { cb(map) } catch (_: Throwable) {}
    }

    private fun run(items: List<Item>, title: String, taskId: String) {
        val states = items.map { State() }
        var completed = 0
        var failed = 0
        fun summaryLines(): List<String> = items.mapIndexed { i, it ->
            val s = states[i]
            when (s.state) {
                "done" -> "✓ " + it.name
                "failed" -> "✗ " + it.name
                else -> s.pct.toString() + "% " + it.name
            }
        }
        fun postSummary(ongoing: Boolean, doneText: String) {
            val pct = (completed + failed) * 100 / items.size.coerceAtLeast(1)
            nm().notify(SUMMARY_ID, buildSummary(title, summaryLines(), if (ongoing) pct else null, ongoing, doneText))
        }
        postSummary(true, "下载中 0/" + items.size)
        emit(mapOf("type" to "start", "taskId" to taskId, "count" to items.size))
        for ((idx, item) in items.withIndex()) {
            if (cancelled) break
            val st = states[idx]
            st.state = "running"
            var lastNotify = 0L
            try {
                val (uri, size) = downloadOne(item, st) { pct, done, total ->
                    val now = System.currentTimeMillis()
                    if (now - lastNotify > 180 || pct >= 100) {
                        lastNotify = now
                        st.pct = pct; st.done = done; st.total = total
                        val sizeText = if (total > 0) fmtBytes(done) + " / " + fmtBytes(total) else fmtBytes(done)
                        val text = pct.toString() + "%  " + sizeText
                        nm().notify(BASE_ID + idx, buildChild(item, st, true, text))
                        postSummary(true, "下载中 " + (completed + failed + 1) + "/" + items.size)
                        emit(mapOf("type" to "progress", "taskId" to taskId, "index" to idx, "name" to item.name, "pct" to pct, "done" to done, "total" to total, "completed" to completed, "failed" to failed, "count" to items.size))
                    }
                }
                st.uri = uri
                st.state = "done"
                st.pct = 100
                completed++
                nm().notify(BASE_ID + idx, buildChild(item, st, false, "下载完成，点击打开"))
                log("done " + item.name + " size=" + size + " uri=" + uri)
            } catch (t: Throwable) {
                st.state = "failed"
                failed++
                nm().notify(BASE_ID + idx, buildChild(item, st, false, "下载失败：" + (t.message ?: "未知错误")))
                log("failed " + item.name + ": " + t.message)
            }
            postSummary(true, "下载中 " + (completed + failed) + "/" + items.size)
            emit(mapOf("type" to "item", "taskId" to taskId, "index" to idx, "name" to item.name, "state" to st.state, "completed" to completed, "failed" to failed, "count" to items.size))
        }
        val doneText = if (failed == 0) "下载完成 " + completed + " 个文件" else "下载完成 " + completed + " 个，失败 " + failed + " 个"
        postSummary(false, doneText)
        emit(mapOf("type" to "done", "taskId" to taskId, "completed" to completed, "failed" to failed, "count" to items.size, "cancelled" to cancelled))
        handlerStop()
    }

    private fun handlerStop() {
        try {
            stopForeground(STOP_FOREGROUND_DETACH)
        } catch (_: Throwable) {
        }
        worker = null
        stopSelf()
    }

    private fun fmtBytes(v: Long): String {
        if (v <= 0) return "0 B"
        if (v < 1024) return v.toString() + " B"
        if (v < 1024 * 1024) return (v / 1024).toString() + " KB"
        return String.format("%.1f MB", v / 1024.0 / 1024.0)
    }

    private fun downloadOne(item: Item, st: State, onProgress: (Int, Long, Long) -> Unit): Pair<Uri, Long> {
        val conn = (URL(item.url).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15000
            readTimeout = 30000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36")
            setRequestProperty("Referer", "https://www.douyin.com/")
            setRequestProperty("Accept", "*/*")
        }
        val code = conn.responseCode
        if (code !in 200..299) {
            conn.disconnect()
            throw IllegalStateException("HTTP " + code)
        }
        val total = conn.contentLengthLong
        st.total = total
        val input = conn.inputStream
        var uri: Uri
        var out: java.io.OutputStream
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, item.name)
                put(MediaStore.MediaColumns.MIME_TYPE, item.mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/QingYu/" + item.subdir)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val insertUri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法创建下载文件")
            uri = insertUri
            out = resolver.openOutputStream(insertUri) ?: throw IllegalStateException("无法写入下载文件")
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "QingYu/" + item.subdir)
            if (!dir.exists()) dir.mkdirs()
            val f = File(dir, item.name)
            uri = Uri.fromFile(f)
            out = java.io.FileOutputStream(f)
        }
        var done = 0L
        var lastPct = -1
        try {
            out.use { os ->
                input.use { ins ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        if (cancelled) throw IllegalStateException("已取消")
                        val n = ins.read(buf)
                        if (n <= 0) break
                        os.write(buf, 0, n)
                        done += n
                        val pct = if (total > 0) ((done * 100) / total).toInt() else 0
                        if (pct != lastPct) {
                            lastPct = pct
                            onProgress(pct.coerceIn(0, 99), done, total)
                        }
                    }
                    os.flush()
                }
            }
        } catch (t: Throwable) {
            try { out.close() } catch (_: Throwable) {}
            conn.disconnect()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try { contentResolver.delete(uri, null, null) } catch (_: Throwable) {}
            }
            throw t
        }
        conn.disconnect()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val cv = ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }
            try { contentResolver.update(uri, cv, null, null) } catch (_: Throwable) {}
        } else {
            val path = uri.path ?: ""
            MediaScannerConnection.scanFile(applicationContext, arrayOf(path), arrayOf(item.mime), null)
            try {
                uri = FileProvider.getUriForFile(applicationContext, packageName + ".fileprovider", File(path))
            } catch (_: Throwable) {
            }
        }
        onProgress(100, done, total.coerceAtLeast(done))
        return Pair(uri, done)
    }
}