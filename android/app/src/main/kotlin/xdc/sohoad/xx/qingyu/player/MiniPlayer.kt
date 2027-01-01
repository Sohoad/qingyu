package xdc.sohoad.xx.qingyu.player

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.text.TextUtils
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import kotlin.math.min

/// 后台悬浮小窗：系统悬浮窗 + ExoPlayer 官方 PlayerView 控制条（不手绘按钮）。
/// 播放列表从当前视频开始，loop=单个视频循环（用户设置）；否则播完自动切下一条。
@OptIn(UnstableApi::class)
class MiniPlayer(
    private val context: Context,
    var onExpand: (Int, Long) -> Unit,
) {
    companion object {
        /** 进程级唯一的小窗实例：FlutterEngine 被系统回收/重附着时小窗继续存在。 */
        @Volatile
        var active: MiniPlayer? = null
    }

    val currentIndex: Int get() = player?.currentMediaItemIndex ?: 0
    val currentPositionMs: Long get() = player?.currentPosition ?: 0L
    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private var root: FrameLayout? = null
    private var player: ExoPlayer? = null
    private var titleView: TextView? = null
    private var titles: List<String> = emptyList()

    val isShowing: Boolean get() = root != null

    @SuppressLint("ClickableViewAccessibility", "SetTextI18n")
    fun show(
        items: List<Pair<String, String>>,
        startIndex: Int,
        positionMs: Long,
        autoPlay: Boolean,
        loop: Boolean,
        aspect: Double,
    ) {
        hide()
        if (items.isEmpty()) return
        titles = items.map { it.second }
        val dm = context.resources.displayMetrics
        val density = dm.density
        fun dp(v: Int) = (v * density).toInt()
        val safeAspect = if (aspect > 0.2 && aspect < 5.0) aspect else 16.0 / 9.0
        val w: Int
        val h: Int
        if (safeAspect >= 1.0) {
            w = (dm.widthPixels * 0.56f).toInt().coerceAtLeast(dp(220))
            h = (w / safeAspect).toInt().coerceAtLeast(dp(140))
        } else {
            h = min((dm.heightPixels * 0.46f).toInt(), dp(360))
            w = (h * safeAspect).toInt().coerceAtLeast(dp(150))
        }
        val container = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                cornerRadius = dp(14).toFloat()
                setColor(Color.BLACK)
            }
            clipToOutline = true
        }
        val httpFactory = DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(
                mapOf(
                    "Referer" to "https://www.douyin.com/",
                    "Origin" to "https://www.douyin.com",
                    "Accept" to "*/*",
                    "User-Agent" to "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36",
                ),
            )
            .setAllowCrossProtocolRedirects(true)
        val exo = ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(httpFactory))
            .build()
        val start = startIndex.coerceIn(0, items.size - 1)
        exo.setMediaItems(items.map { MediaItem.fromUri(it.first) }, start, if (positionMs > 0) positionMs else 0L)
        exo.repeatMode = if (loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
        exo.prepare()
        exo.playWhenReady = autoPlay
        val playerView = PlayerView(context).apply {
            player = exo
            useController = true
            controllerAutoShow = true
            controllerShowTimeoutMs = 3000
            setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
            setShutterBackgroundColor(Color.BLACK)
        }
        container.addView(playerView, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        // 顶部拖动条（透明细条：拖动移动窗口，点击回到 App）
        val strip = TextView(context).apply {
            text = titles.getOrElse(start) { "正在播放" }
            setTextColor(Color.WHITE)
            textSize = 10f
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(8), dp(2), dp(8), dp(2))
            setBackgroundColor(Color.parseColor("#66000000"))
        }
        titleView = strip
        container.addView(strip, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(22), Gravity.TOP))
        exo.addListener(object : Player.Listener {
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                val idx = exo.currentMediaItemIndex
                strip.text = titles.getOrElse(idx) { "正在播放" }
            }
        })
        val lp = WindowManager.LayoutParams(
            w,
            h,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            x = dp(12)
            y = dp(140)
        }
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var moved = false
        strip.setOnTouchListener { _, ev ->
            when (ev.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.rawX
                    downY = ev.rawY
                    startX = lp.x
                    startY = lp.y
                    moved = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = ev.rawX - downX
                    val dy = ev.rawY - downY
                    if (dx * dx + dy * dy > 16f) moved = true
                    lp.x = startX - dx.toInt()
                    lp.y = startY + dy.toInt()
                    try {
                        windowManager.updateViewLayout(container, lp)
                    } catch (_: Throwable) {
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!moved) {
                        val idx = exo.currentMediaItemIndex
                        val pos = exo.currentPosition
                        hide()
                        onExpand(idx, pos)
                    }
                    true
                }
                else -> true
            }
        }
        player = exo
        root = container
        try {
            windowManager.addView(container, lp)
            active = this
            Log.i("qingyuPlayer", "mini shown ${w}x${h} items=${items.size} start=$start pos=$positionMs autoPlay=$autoPlay loop=$loop")
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "mini addView failed: ${t.message}")
            exo.release()
            player = null
            root = null
        }
    }

    fun hide() {
        val p = player
        player = null
        try {
            if (p != null) p.release()
        } catch (_: Throwable) {
        }
        val v = root
        root = null
        if (active === this) active = null
        try {
            if (v != null) windowManager.removeView(v)
        } catch (_: Throwable) {
        }
        val caller = Throwable().stackTrace.take(4).joinToString(" <-") { it.className.substringAfterLast('.') + "." + it.methodName }
        Log.i("qingyuPlayer", "mini hidden from $caller")
    }
}
