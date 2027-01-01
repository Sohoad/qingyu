package xdc.sohoad.xx.qingyu.player

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.util.Log
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

/**
 * 进度条拖动预览：用 MediaMetadataRetriever 从视频地址抽指定时刻的一帧（JPEG）。
 * 同一地址复用 retriever；只保留最新一次请求（旧的丢弃）。
 */
class ThumbnailProvider {

    private val executor = Executors.newSingleThreadExecutor()
    private val lock = Any()
    private val latest = AtomicLong(0)
    private var cachedUrl: String? = null
    private var cachedRetriever: MediaMetadataRetriever? = null

    private val headers = mapOf(
        "Referer" to "https://www.douyin.com/",
        "User-Agent" to
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36",
    )

    /** 返回 JPEG 字节；失败返回 null。callback 在主线程调用。 */
    fun fetch(url: String, positionMs: Long, maxWidth: Int, mainHandler: android.os.Handler, callback: (ByteArray?) -> Unit) {
        val token = latest.incrementAndGet()
        executor.execute {
            if (latest.get() != token) return@execute
            val bytes = try {
                val r = retrieverFor(url)
                val timeUs = positionMs.coerceAtLeast(0L) * 1000L
                val raw = r.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                if (raw == null) {
                    Log.w("qingyuThumb", "null frame at ${positionMs}ms")
                    null
                } else {
                    val w = maxWidth.coerceAtLeast(64).coerceAtMost(raw.width)
                    val h = (raw.height.toLong() * w / raw.width).toInt().coerceAtLeast(1)
                    val scaled = if (w != raw.width) Bitmap.createScaledBitmap(raw, w, h, true) else raw
                    val out = ByteArrayOutputStream()
                    scaled.compress(Bitmap.CompressFormat.JPEG, 70, out)
                    if (scaled !== raw) scaled.recycle()
                    raw.recycle()
                    out.toByteArray()
                }
            } catch (t: Throwable) {
                Log.w("qingyuThumb", "fetch failed: ${t.message}")
                null
            }
            if (latest.get() != token) return@execute
            mainHandler.post { callback(bytes) }
        }
    }

    private fun retrieverFor(url: String): MediaMetadataRetriever {
        synchronized(lock) {
            val existing = cachedRetriever
            if (url == cachedUrl && existing != null) return existing
            existing?.let { runCatching { it.release() } }
            val r = MediaMetadataRetriever()
            r.setDataSource(url, headers)
            cachedUrl = url
            cachedRetriever = r
            Log.i("qingyuThumb", "retriever ready ${url.take(70)}")
            return r
        }
    }
}
