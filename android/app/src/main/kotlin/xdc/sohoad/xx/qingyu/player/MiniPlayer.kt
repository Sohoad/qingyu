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
import kotlin.math.hypot
import kotlin.math.min

/// 悬浮小窗根视图：任意位置单指拖动移动窗口，双指捏合缩放窗口；轻点事件继续交给 PlayerView。
private class MiniOverlayView(context: Context) : FrameLayout(context) {
    var onDrag: ((Float, Float) -> Unit)? = null
    var onResize: ((Float, Float) -> Unit)? = null
    var onGestureStart: (() -> Unit)? = null

    private var downRawX = 0f
    private var downRawY = 0f
    private var moved = false
    private var dragging = false
    private var resizing = false
    private var startDist = 0f
    private var startW = 0f
    private var startH = 0f
    private val slop = 12f

    private fun beginGesture(ev: MotionEvent) {
        onGestureStart?.invoke()
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downRawX = ev.rawX
                downRawY = ev.rawY
                moved = false
                dragging = false
                resizing = false
                return super.dispatchTouchEvent(ev)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                if (ev.pointerCount >= 2) {
                    resizing = true
                    dragging = false
                    moved = true
                    startDist = dist(ev)
                    if (startDist <= 1f) startDist = 1f
                    startW = width.toFloat()
                    startH = height.toFloat()
                    beginGesture(ev)
                    return true
                }
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                if (resizing || ev.pointerCount >= 2) {
                    if (!resizing) {
                        resizing = true
                        startDist = dist(ev).coerceAtLeast(1f)
                        startW = width.toFloat()
                        startH = height.toFloat()
                        moved = true
                        beginGesture(ev)
                    }
                    val d = dist(ev)
                    val scale = (d / startDist).coerceIn(0.4f, 3.0f)
                    onResize?.invoke(startW * scale, startH * scale)
                    return true
                }
                val dx = ev.rawX - downRawX
                val dy = ev.rawY - downRawY
                if (!dragging) {
                    if (hypot(dx, dy) > slop) {
                        dragging = true
                        moved = true
                        beginGesture(ev)
                    } else {
                        return super.dispatchTouchEvent(ev)
                    }
                }
                onDrag?.invoke(dx, dy)
                return true
            }
            MotionEvent.ACTION_POINTER_UP -> {
                if (resizing && ev.pointerCount <= 2) {
                    resizing = false
                    // 剩下一根手指继续拖：以当前手指位置为新起点。
                    val idx = if (ev.actionIndex == 0) 1 else 0
                    if (idx < ev.pointerCount) {
                        downRawX = ev.getRawX(idx)
                        downRawY = ev.getRawY(idx)
                        dragging = true
                    }
                }
                return true
            }
            MotionEvent.ACTION_UP -> {
                if (dragging || resizing || moved) {
                    dragging = false
                    resizing = false
                    moved = false
                    return true
                }
                return super.dispatchTouchEvent(ev)
            }
            MotionEvent.ACTION_CANCEL -> {
                dragging = false
                resizing = false
                moved = false
                return super.dispatchTouchEvent(ev)
            }
        }
        return super.dispatchTouchEvent(ev)
    }

    private fun dist(ev: MotionEvent): Float {
        if (ev.pointerCount < 2) return 1f
        val dx = ev.getRawX(0) - ev.getRawX(1)
        val dy = ev.getRawY(0) - ev.getRawY(1)
        return hypot(dx, dy)
    }
}

/// 后台悬浮小窗：系统悬浮窗 + ExoPlayer 官方 PlayerView 控制条（不手绘按钮）。
/// 任意位置拖动、双指缩放；播放列表从当前视频开始，loop=单个视频循环，否则播完自动下一条。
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

    private val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private var root: MiniOverlayView? = null
    private var player: ExoPlayer? = null
    private var titleView: TextView? = null
    private var titles: List<String> = emptyList()
    private var lp: WindowManager.LayoutParams? = null
    private var dragBaseX = 0
    private var dragBaseY = 0
    private var resizeBaseW = 0
    private var resizeBaseH = 0
    private val dm get() = context.resources.displayMetrics
    private val density get() = dm.density

    private fun dp(v: Int): Int = (v * density).toInt()

    val isShowing: Boolean get() = root != null
    val currentIndex: Int get() = player?.currentMediaItemIndex ?: 0
    val currentPositionMs: Long get() = player?.currentPosition ?: 0L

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
        val container = MiniOverlayView(context).apply {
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
        // 顶部细标题条：显示作者；点击回到 App。拖动/缩放由根视图统一处理（任意位置都可以）。
        val strip = TextView(context).apply {
            text = titles.getOrElse(start) { "正在播放" }
            setTextColor(Color.WHITE)
            textSize = 10f
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(dp(8), dp(2), dp(8), dp(2))
            setBackgroundColor(Color.parseColor("#66000000"))
            setOnClickListener {
                val idx = exo.currentMediaItemIndex
                val pos = exo.currentPosition
                hide()
                onExpand(idx, pos)
            }
        }
        titleView = strip
        container.addView(strip, FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(22), Gravity.TOP))
        exo.addListener(object : Player.Listener {
            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                val idx = exo.currentMediaItemIndex
                strip.text = titles.getOrElse(idx) { "正在播放" }
            }
        })
        val params = WindowManager.LayoutParams(
            w,
            h,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            else WindowManager.LayoutParams.TYPE_PHONE,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (dm.widthPixels - w - dp(12)).coerceAtLeast(0)
            y = dp(140)
        }
        lp = params
        container.onGestureStart = {
            dragBaseX = params.x
            dragBaseY = params.y
            resizeBaseW = params.width
            resizeBaseH = params.height
        }
        container.onDrag = drag@{ dx, dy ->
            val p = lp ?: return@drag
            p.x = (dragBaseX + dx.toInt()).coerceIn(0, (dm.widthPixels - p.width).coerceAtLeast(0))
            p.y = (dragBaseY + dy.toInt()).coerceIn(0, (dm.heightPixels - p.height).coerceAtLeast(0))
            try {
                windowManager.updateViewLayout(container, p)
            } catch (_: Throwable) {
            }
        }
        container.onResize = resize@{ newW, newH ->
            val p = lp ?: return@resize
            val minW = dp(120)
            val maxW = (dm.widthPixels * 0.92f).toInt()
            val minH = dp(80)
            val maxH = (dm.heightPixels * 0.82f).toInt()
            val ww = newW.toInt().coerceIn(minW, maxW)
            val hh = (resizeBaseH.toFloat() * ww / resizeBaseW.coerceAtLeast(1)).toInt().coerceIn(minH, maxH)
            p.width = ww
            p.height = hh
            p.x = p.x.coerceIn(0, (dm.widthPixels - ww).coerceAtLeast(0))
            p.y = p.y.coerceIn(0, (dm.heightPixels - hh).coerceAtLeast(0))
            try {
                windowManager.updateViewLayout(container, p)
            } catch (_: Throwable) {
            }
        }
        player = exo
        root = container
        try {
            windowManager.addView(container, params)
            active = this
            Log.i("qingyuPlayer", "mini shown ${w}x${h} items=${items.size} start=$start pos=$positionMs autoPlay=$autoPlay loop=$loop")
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "mini addView failed: ${t.message}")
            exo.release()
            player = null
            root = null
            lp = null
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
        lp = null
        if (active === this) active = null
        try {
            if (v != null) windowManager.removeView(v)
        } catch (_: Throwable) {
        }
        val caller = Throwable().stackTrace.take(3).joinToString(" <-") { it.className.substringAfterLast('.') + "." + it.methodName }
        Log.i("qingyuPlayer", "mini hidden from $caller")
    }
}
