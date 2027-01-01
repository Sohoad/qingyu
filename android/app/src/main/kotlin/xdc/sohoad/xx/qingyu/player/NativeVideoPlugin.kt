package xdc.sohoad.xx.qingyu.player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.Log
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import androidx.media3.exoplayer.upstream.DefaultBandwidthMeter
import io.flutter.view.TextureRegistry

/** 播放器向 Flutter 回调事件（status / position / error，均带 playerId、textureId）。 */
interface NativeVideoHost {
    fun emitEvent(event: Map<String, Any?>)
    fun onPlayerDisposed(playerId: Int) {}
}

/**
 * 多实例播放器桥（外部纹理版）：每个播放器一个 ExoPlayer，渲染进 Flutter 的 TextureRegistry 纹理。
 * Dart 侧用 `Texture(textureId: …)` 显示，整屏滚动/手势全部走 Flutter 自己的渲染树，
 * 平台视图不再参与触摸，屏幕外的相邻页也能提前 prepare。
 */
class NativeVideoPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    NativeVideoHost {

    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var textureRegistry: TextureRegistry? = null
    private var appContext: Context? = null
    private val players = mutableMapOf<Int, TextureVideoPlayer>()
    private var nextPlayerId = 1
    private val thumbnails = ThumbnailProvider()
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())
    private var bandwidthMeter: DefaultBandwidthMeter? = null
    private var miniPlayer: MiniPlayer? = null
    private var miniEnabled = false
    private var miniPlaylist: List<Pair<String, String>> = emptyList()
    private var miniLoop = true
    private var miniAspect = 16.0 / 9.0
    private var lastActivePlayerId = 0
    private var bgMiniHandled = false
    private var leaveWasPlaying = false
    private var leaveAtMs = 0L
    private val imageExecutor = Executors.newFixedThreadPool(2)

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        instance = this
        appContext = binding.applicationContext
        // 引擎被回收后重附着：接管仍在显示的小窗（重新绑定回调）。
        val sharedMini = MiniPlayer.active
        if (sharedMini != null) {
            miniPlayer = sharedMini
            bindMiniExpand(sharedMini)
        }
        textureRegistry = binding.textureRegistry
        bandwidthMeter = DefaultBandwidthMeter.Builder(binding.applicationContext).build()
        methodChannel = MethodChannel(binding.binaryMessenger, CHANNEL_METHODS).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, CHANNEL_EVENTS).also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        // 注意：这里不隐藏悬浮小窗——Activity 被系统回收时引擎会 detach，小窗要留在桌面继续播放
        // （进程级 MiniPlayer.active 持有它，重新附着时接管）。
        miniPlayer = null
        if (instance === this) instance = null
        players.values.toList().forEach { it.dispose() }
        players.clear()
        eventSink = null
        methodChannel = null
        eventChannel = null
        textureRegistry = null
        appContext = null
    }

    private fun bringAppToFront(ctx: Context) {
        try {
            val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: return
            launch.addFlags(
                android.content.Intent.FLAG_ACTIVITY_NEW_TASK or
                    android.content.Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                    android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            ctx.startActivity(launch)
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "bringAppToFront failed: ${t.message}")
        }
    }

    /// 给已存在的小窗重新绑定「展开回 App」回调（引擎重建后 methodChannel 变了）。
    private fun bindMiniExpand(mp: MiniPlayer) {
        val ctx = appContext
        mp.onExpand = { idx, position ->
            mp.hide()
            if (ctx != null) bringAppToFront(ctx)
            methodChannel?.invokeMethod(
                "miniAction",
                mapOf("action" to "expand", "index" to idx, "positionMs" to position),
            )
        }
    }

    /// 用户按 Home/上滑回桌面（onUserLeaveHint）时立刻暂停：不等 Activity onPause/onStop 的转场完成。
    fun pauseForLeave() {
        var anyPlaying = false
        for (p in players.values) {
            try {
                if (p.isPlayingNow()) anyPlaying = true
                p.pause()
            } catch (_: Throwable) {
            }
        }
        if (anyPlaying) {
            leaveWasPlaying = true
            leaveAtMs = System.currentTimeMillis()
        }
        Log.i("qingyuPlayer", "onUserLeaveHint: paused all (wasPlaying=$anyPlaying)")
    }

    /// Activity onPause/onStop 调用：记录当前播放器进度并立刻暂停应用内播放；若开了小窗，同步秒弹小窗（不等 Dart）。
    fun handleAppBackground() {
        val pid = lastActivePlayerId
        val cur = players[pid]
        val pos = cur?.currentPositionMs() ?: 0L
        val stillPlaying = cur?.isPlayingNow() ?: false
        val leftRecently = System.currentTimeMillis() - leaveAtMs < 3000L
        val wasPlaying = stillPlaying || (leftRecently && leaveWasPlaying)
        leaveWasPlaying = false
        leaveAtMs = 0L
        pauseAllForBackground()
        if (bgMiniHandled) return
        bgMiniHandled = true
        val ctx = appContext ?: return
        if (!miniEnabled || miniPlaylist.isEmpty()) return
        if (!android.provider.Settings.canDrawOverlays(ctx)) return
        try {
            if (miniPlayer == null) {
                val existing = MiniPlayer.active
                if (existing != null) {
                    miniPlayer = existing
                } else {
                    miniPlayer = MiniPlayer(ctx, onExpand = { idx, position ->
                        miniPlayer?.hide()
                        bringAppToFront(ctx)
                        methodChannel?.invokeMethod(
                            "miniAction",
                            mapOf("action" to "expand", "index" to idx, "positionMs" to position),
                        )
                    })
                }
            }
            miniPlayer?.let { bindMiniExpand(it) }
            miniPlayer?.show(miniPlaylist, 0, pos, wasPlaying, miniLoop, miniAspect)
            Log.i("qingyuPlayer", "mini instant shown items=${miniPlaylist.size} pos=$pos wasPlaying=$wasPlaying")
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "mini instant show failed: ${t.message}")
        }
    }

    /** 退到后台时立刻暂停所有应用内播放器（悬浮小窗用独立播放器，不受影响）。 */
    fun pauseAllForBackground() {
        for (p in players.values) {
            try {
                p.pause()
            } catch (_: Throwable) {
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "log" -> {
                Log.i("qingyuFeed", call.argument<String>("message") ?: "")
                result.success(null)
                return
            }
            "create" -> {
                val registry = textureRegistry
                val context = appContext
                if (registry == null || context == null) {
                    result.error("NO_ENGINE", "引擎未就绪", null)
                    return
                }
                try {
                    val id = nextPlayerId++
                    val meter = bandwidthMeter
                        ?: DefaultBandwidthMeter.Builder(context).build().also { bandwidthMeter = it }
                    val player = TextureVideoPlayer(context, id, this, registry, meter)
                    players[id] = player
                    result.success(mapOf("playerId" to id, "textureId" to player.textureId))
                } catch (t: Throwable) {
                    Log.e("qingyuPlayer", "create failed: ${t.message}", t)
                    result.error("CREATE_FAILED", t.message ?: "创建播放器失败", null)
                }
                return
            }
            "openUrl" -> {
                val url = call.argument<String>("url") ?: ""
                try {
                    val intent = android.content.Intent(
                        android.content.Intent.ACTION_VIEW,
                        android.net.Uri.parse(url),
                    )
                    intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                    appContext?.startActivity(intent)
                } catch (t: Throwable) {
                    Log.w("qingyuFeed", "openUrl failed: ${t.message}")
                }
                result.success(null)
                return
            }
            "getBandwidth" -> {
                val estimate = bandwidthMeter?.bitrateEstimate ?: -1L
                result.success(estimate)
                return
            }
            "thumbnail" -> {
                val url = call.argument<String>("url") ?: ""
                val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                val maxWidth = call.argument<Int>("maxWidth") ?: 320
                if (url.isBlank()) {
                    result.success(null)
                } else {
                    thumbnails.fetch(url, positionMs, maxWidth, mainHandler) { bytes ->
                        try {
                            result.success(bytes)
                        } catch (t: Throwable) {
                            Log.w("qingyuThumb", "result failed: ${t.message}")
                        }
                    }
                }
                return
            }
            "hasOverlayPermission" -> {
                val ctx = appContext
                result.success(ctx != null && android.provider.Settings.canDrawOverlays(ctx))
                return
            }
            "requestOverlayPermission" -> {
                try {
                    val ctx = appContext
                    if (ctx != null) {
                        val i = android.content.Intent(
                            android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            android.net.Uri.parse("package:${ctx.packageName}"),
                        )
                        i.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                        ctx.startActivity(i)
                    }
                } catch (t: Throwable) {
                    Log.w("qingyuPlayer", "requestOverlayPermission failed: ${t.message}")
                }
                result.success(null)
                return
            }
            "decodeImage" -> {
                // 评论图片/表情包/HDR/HEIC 预览：下载并用系统 BitmapFactory 解码（支持 HEIF/AVIF），
                // GIF/WebP 返回原始字节让 Flutter 播放动画；其它格式转 JPEG 返回。
                val url = call.argument<String>("url") ?: ""
                if (url.isBlank()) {
                    result.success(null)
                    return
                }
                imageExecutor.execute {
                    try {
                        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
                            connectTimeout = 8000
                            readTimeout = 12000
                            setRequestProperty("Referer", "https://www.douyin.com/")
                            setRequestProperty(
                                "User-Agent",
                                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36",
                            )
                        }
                        val bytes = conn.inputStream.use { it.readBytes() }
                        conn.disconnect()
                        val headLen = minOf(12, bytes.size)
                        val head = String(bytes, 0, headLen, Charsets.ISO_8859_1)
                        if (head.startsWith("GIF8") || head.contains("WEBP")) {
                            mainHandler.post { result.success(bytes) }
                        } else {
                            val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                            if (bmp == null) {
                                mainHandler.post { result.success(bytes) }
                            } else {
                                val out = ByteArrayOutputStream()
                                bmp.compress(Bitmap.CompressFormat.JPEG, 92, out)
                                bmp.recycle()
                                mainHandler.post { result.success(out.toByteArray()) }
                            }
                        }
                    } catch (t: Throwable) {
                        Log.w("qingyuPlayer", "decodeImage failed: ${t.message}")
                        mainHandler.post { result.success(null) }
                    }
                }
                return
            }
            "setMiniEnabled" -> {
                miniEnabled = call.argument<Boolean>("enabled") ?: false
                if (!miniEnabled) {
                    try {
                        (miniPlayer ?: MiniPlayer.active)?.hide()
                    } catch (_: Throwable) {
                    }
                }
                result.success(null)
                return
            }
            "updateMiniSource" -> {
                val raw = call.argument<List<*>>("items") ?: emptyList<Any>()
                miniPlaylist = raw.mapNotNull { m ->
                    if (m is Map<*, *>) {
                        val u = m["url"]?.toString() ?: ""
                        if (u.isBlank()) null else u to (m["title"]?.toString() ?: "")
                    } else {
                        null
                    }
                }
                miniLoop = call.argument<Boolean>("loop") ?: true
                miniAspect = call.argument<Number>("aspect")?.toDouble() ?: (16.0 / 9.0)
                result.success(null)
                return
            }
            "isMiniPlayerShown" -> {
                result.success((miniPlayer ?: MiniPlayer.active)?.isShowing ?: false)
                return
            }
            "consumeMiniExpand" -> {
                result.success(consumeMiniExpand())
                return
            }
            "hideMiniPlayer" -> {
                Log.i("qingyuPlayer", "hideMiniPlayer called from Dart")
                try {
                    miniPlayer?.hide()
                } catch (_: Throwable) {
                }
                result.success(null)
                return
            }
            "showMiniPlayer" -> {
                val ctx = appContext
                val rawItems = call.argument<List<*>>("items") ?: emptyList<Any>()
                val items = rawItems.mapNotNull { m ->
                    if (m is Map<*, *>) {
                        val u = m["url"]?.toString() ?: ""
                        if (u.isBlank()) null else u to (m["title"]?.toString() ?: "")
                    } else {
                        null
                    }
                }
                val startIndex = call.argument<Int>("startIndex") ?: 0
                val pos = call.argument<Number>("positionMs")?.toLong() ?: 0L
                val autoPlay = call.argument<Boolean>("autoPlay") ?: true
                val loop = call.argument<Boolean>("loop") ?: true
                val aspect = call.argument<Number>("aspect")?.toDouble() ?: (16.0 / 9.0)
                if (ctx == null || items.isEmpty() || !android.provider.Settings.canDrawOverlays(ctx)) {
                    result.success(false)
                    return
                }
                try {
                    if (miniPlayer == null) {
                        val existing = MiniPlayer.active
                        if (existing != null) {
                            miniPlayer = existing
                        } else {
                            miniPlayer = MiniPlayer(
                                ctx,
                                onExpand = { idx, position ->
                                    miniPlayer?.hide()
                                    bringAppToFront(ctx)
                                    methodChannel?.invokeMethod(
                                        "miniAction",
                                        mapOf("action" to "expand", "index" to idx, "positionMs" to position),
                                    )
                                },
                            )
                        }
                    }
                    miniPlayer?.let { bindMiniExpand(it) }
                    miniPlayer?.show(items, startIndex, pos, autoPlay, loop, aspect)
                    result.success(miniPlayer?.isShowing ?: false)
                } catch (t: Throwable) {
                    Log.w("qingyuPlayer", "showMiniPlayer failed: ${t.message}")
                    result.success(false)
                }
                return
            }
            "dispose" -> {
                val playerId = call.argument<Int>("playerId")
                val player = playerId?.let { players.remove(it) }
                try {
                    player?.dispose()
                } catch (t: Throwable) {
                    Log.w("qingyuPlayer", "dispose failed: ${t.message}")
                }
                result.success(null)
                return
            }
        }
        val playerId = call.argument<Int>("playerId")
        val player = playerId?.let { players[it] }
        if (player == null) {
            result.error("NO_PLAYER", "播放器不存在: $playerId", null)
            return
        }
        when (call.method) {
            "prepare" -> {
                val url = call.argument<String>("url")
                if (url.isNullOrBlank()) {
                    result.error("INVALID_ARGUMENT", "url 为空", null)
                } else {
                    player.prepare(
                        url,
                        call.argument<Boolean>("autoPlay") ?: false,
                        call.argument<Int>("videoWidth") ?: 0,
                        call.argument<Int>("videoHeight") ?: 0,
                    )
                    result.success(null)
                }
            }
            "play" -> { lastActivePlayerId = playerId; player.play(); result.success(null) }
            "pause" -> { player.pause(); result.success(null) }
            "seekTo" -> {
                player.seekTo(call.argument<Number>("positionMs")?.toLong() ?: 0L)
                result.success(null)
            }
            "setLoop" -> {
                player.setLoop(call.argument<Boolean>("loop") ?: true)
                result.success(null)
            }
            "setSpeed" -> {
                player.setSpeed(call.argument<Number>("speed")?.toFloat() ?: 1f)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) { eventSink = null }

    override fun emitEvent(event: Map<String, Any?>) { eventSink?.success(event) }

    override fun onPlayerDisposed(playerId: Int) { players.remove(playerId) }

    companion object {
        const val CHANNEL_METHODS = "qingyu/player"
        const val CHANNEL_EVENTS = "qingyu/player_events"

        @Volatile
        var instance: NativeVideoPlugin? = null

        /** 回到 App 时调用：收起悬浮小窗，记下小窗当时播到哪一条/哪个位置，交给 Flutter 对齐。 */
        @Volatile
        private var pendingMiniExpand: Map<String, Any?>? = null

        @JvmStatic
        fun onAppForeground() {
            try {
                instance?.bgMiniHandled = false
                val shared = MiniPlayer.active ?: instance?.miniPlayer ?: return
                if (!shared.isShowing) return
                val idx = shared.currentIndex
                val pos = shared.currentPositionMs
                shared.hide()
                pendingMiniExpand = mapOf("index" to idx, "positionMs" to pos)
                Log.i("qingyuPlayer", "foreground: mini collapsed idx=$idx pos=$pos")
                instance?.methodChannel?.invokeMethod(
                    "miniAction",
                    mapOf("action" to "expand", "index" to idx, "positionMs" to pos),
                )
            } catch (_: Throwable) {
            }
        }

        @JvmStatic
        fun consumeMiniExpand(): Map<String, Any?>? {
            val v = pendingMiniExpand
            pendingMiniExpand = null
            return v
        }

        /** 用户即将离开界面（Home/上滑回桌面）时调用：立刻暂停。 */
        @JvmStatic
        fun onUserLeaving() {
            try {
                instance?.pauseForLeave()
            } catch (_: Throwable) {
            }
        }

        /** Activity onStop 时调用：应用内所有播放器立刻暂停。 */
        @JvmStatic
        fun onAppBackground() {
            try {
                instance?.handleAppBackground()
            } catch (_: Throwable) {
            }
        }
    }
}
