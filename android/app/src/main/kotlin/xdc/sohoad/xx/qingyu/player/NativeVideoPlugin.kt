package xdc.sohoad.xx.qingyu.player

import android.content.Context
import android.util.Log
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

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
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
        players.values.toList().forEach { it.dispose() }
        players.clear()
        eventSink = null
        methodChannel = null
        eventChannel = null
        textureRegistry = null
        appContext = null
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
            "play" -> { player.play(); result.success(null) }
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
    }
}
