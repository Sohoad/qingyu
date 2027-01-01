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
import android.view.SurfaceView
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory

/// 后台悬浮小窗播放器：系统悬浮窗（TYPE_APPLICATION_OVERLAY）+ 独立 ExoPlayer。
/// 控件：播放/暂停、点赞（回调 Flutter）、展开（回到 App）、关闭。标题条可拖动。
@OptIn(UnstableApi::class)
class MiniPlayer(
    private val context: Context,
    private val onLike: () -> Unit,
    private val onExpand: () -> Unit,
    private val onClosed: () -> Unit,
) {
    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private var root: FrameLayout? = null
    private var player: ExoPlayer? = null
    private var playBtn: TextView? = null

    val isShowing: Boolean get() = root != null

    @SuppressLint("ClickableViewAccessibility")
    fun show(url: String, positionMs: Long, autoPlay: Boolean, title: String) {
        hide()
        val dm = context.resources.displayMetrics
        val density = dm.density
        fun dp(v: Int) = (v * density).toInt()
        val w = (dm.widthPixels * 0.52f).toInt().coerceAtLeast(dp(200))
        val h = (w * 16 / 9).coerceAtMost((dm.heightPixels * 0.45f).toInt())
        val container = FrameLayout(context).apply {
            background = GradientDrawable().apply {
                cornerRadius = dp(14).toFloat()
                setColor(Color.BLACK)
            }
            clipToOutline = true
        }
        val surfaceView = SurfaceView(context)
        container.addView(surfaceView, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        val titleView = TextView(context).apply {
            text = title.ifEmpty { "正在播放" }
            setTextColor(Color.WHITE)
            textSize = 11f
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(8), dp(4), dp(8), dp(4))
            setBackgroundColor(Color.parseColor("#80000000"))
        }
        container.addView(titleView, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP))
        val bar = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            setBackgroundColor(Color.parseColor("#99000000"))
            gravity = Gravity.CENTER
}
        fun mkBtn(t: String, cb: () -> Unit): TextView = TextView(context).apply {
            text = t
            setTextColor(Color.WHITE)
            textSize = 16f
            gravity = Gravity.CENTER
            setPadding(dp(10), dp(6), dp(10), dp(6))
            setOnClickListener { cb() }
        }
        val toggle = mkBtn(if (autoPlay) "⏸" else "▶") { togglePlay() }
        val like = mkBtn("❤") { onLike() }
        val expand = mkBtn("⤢") { onExpand() }
        val close = mkBtn("✕") {
            hide()
            onClosed()
        }
        bar.addView(toggle)
        bar.addView(like)
        bar.addView(expand)
        bar.addView(close)
        container.addView(bar, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM))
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
        titleView.setOnTouchListener { _, ev ->
            when (ev.action) {
                MotionEvent.ACTION_DOWN -> {
                    downX = ev.rawX
                    downY = ev.rawY
                    startX = lp.x
                    startY = lp.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    lp.x = startX - (ev.rawX - downX).toInt()
                    lp.y = startY + (ev.rawY - downY).toInt()
                    try {
                        windowManager.updateViewLayout(container, lp)
                    } catch (_: Throwable) {
                    }
                    true
                }
                else -> true
            }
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
        exo.repeatMode = Player.REPEAT_MODE_ONE
        exo.setVideoSurfaceView(surfaceView)
        exo.setMediaItem(MediaItem.fromUri(url))
        exo.prepare()
        if (positionMs > 0) exo.seekTo(positionMs)
        exo.playWhenReady = autoPlay
        exo.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                toggle.text = if (isPlaying) "⏸" else "▶"
            }
        })
        player = exo
        root = container
        playBtn = toggle
        try {
            windowManager.addView(container, lp)
            Log.i("qingyuPlayer", "mini shown ${w}x${h} pos=$positionMs autoPlay=$autoPlay")
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "mini addView failed: ${t.message}")
            exo.release()
            player = null
            root = null
        }
    }

    private fun togglePlay() {
        val p = player ?: return
        if (p.playWhenReady) p.pause() else p.play()
    }

    fun hide() {
        val p = player
        player = null
        try {
            if (p != null) {
                p.setVideoSurfaceView(null)
                p.release()
            }
        } catch (_: Throwable) {
        }
        val v = root
        root = null
        try {
            if (v != null) windowManager.removeView(v)
        } catch (_: Throwable) {
        }
        Log.i("qingyuPlayer", "mini hidden")
    }
}
