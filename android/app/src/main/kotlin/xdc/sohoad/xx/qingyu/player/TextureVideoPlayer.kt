package xdc.sohoad.xx.qingyu.player

import android.content.Context
import android.os.Handler
import android.os.SystemClock
import android.os.Looper
import android.util.Log
import android.view.Surface
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.LoadEventInfo
import androidx.media3.exoplayer.source.MediaLoadData
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.exoplayer.upstream.BandwidthMeter
import androidx.media3.exoplayer.DefaultRenderersFactory
import io.flutter.view.TextureRegistry
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * 一个 ExoPlayer 实例，画面输出到 Flutter 外部纹理：
 *  - 纹理尺寸按视频宽高比设定（短边 ≤ 720），Flutter 侧用 FittedBox 做 crop/fit/fill；
 *  - 相邻页的播放器在屏幕外提前 prepare，滑过去直接 play 就能出画面。
 */
@OptIn(UnstableApi::class)
class TextureVideoPlayer(
    context: Context,
    private val playerId: Int,
    private val host: NativeVideoHost,
    textureRegistry: TextureRegistry,
    bandwidthMeter: BandwidthMeter,
) {
    private val producer: TextureRegistry.SurfaceProducer = textureRegistry.createSurfaceProducer()
    val textureId: Long = producer.id()

    private var surface: Surface? = null
    private var videoWidth = 0
    private var videoHeight = 0
    private var surfaceWidth = 0
    private var surfaceHeight = 0
    private var disposed = false
    private var currentUrl: String = ""
    private var prepareAtMs: Long = 0L
    private var firstFrameLogged: Boolean = false

    private val httpDataSourceFactory = DefaultHttpDataSource.Factory()
        .setTransferListener(bandwidthMeter.transferListener)
        .setDefaultRequestProperties(
            mapOf(
                "Referer" to "https://www.douyin.com/",
                "Origin" to "https://www.douyin.com",
                "Accept" to "*/*",
                "User-Agent" to
                    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/155.0.0.0 Safari/537.36",
            ),
        )
        .setAllowCrossProtocolRedirects(true)
        .setConnectTimeoutMs(4000)
        .setReadTimeoutMs(6000)

    // 高码率/高帧率/HDR/Dolby Vision 支持：解码失败自动回退其它解码器、放开码率/分辨率上限、加大缓冲。
    private val renderersFactory = DefaultRenderersFactory(context)
        .setEnableDecoderFallback(true)
        .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)

    // 起播/重缓冲等待从 3s/6s 降到 1s/1.5s：有一点数据就立刻续播，避免“卡一下等几秒”。
    private val loadControl = DefaultLoadControl.Builder()
        .setBufferDurationsMs(12000, 40000, 1000, 1500)
        .setPrioritizeTimeOverSizeThresholds(true)
        .build()

    private val trackSelector = DefaultTrackSelector(context).apply {
        setParameters(
            buildUponParameters()
                .setMaxVideoSize(Int.MAX_VALUE, Int.MAX_VALUE)
                .setMaxVideoBitrate(Int.MAX_VALUE)
                .setAllowVideoMixedMimeTypeAdaptiveness(true),
        )
    }

    private val player: ExoPlayer = ExoPlayer.Builder(context, renderersFactory)
        .setMediaSourceFactory(DefaultMediaSourceFactory(httpDataSourceFactory))
        .setLoadControl(loadControl)
        .setTrackSelector(trackSelector)
        .build()
        .apply {
            repeatMode = Player.REPEAT_MODE_ONE
            playWhenReady = false
        }

    private val handler = Handler(Looper.getMainLooper())
    private var positionTicker: Runnable? = null
    private var hasMedia = false

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            val st = when (playbackState) {
                Player.STATE_IDLE -> "idle"
                Player.STATE_BUFFERING -> "buffering"
                Player.STATE_READY -> "ready"
                Player.STATE_ENDED -> "ended"
                else -> "?"
            }
            Log.i(
                "qingyuPlayer",
                "state id=$playerId $st pos=${player.currentPosition} buffered=${player.bufferedPosition} " +
                    "sincePrepare=${SystemClock.elapsedRealtime() - prepareAtMs}ms",
            )
            emitStatus()
            syncTicker()
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            Log.i(
                "qingyuPlayer",
                "isPlaying id=$playerId $isPlaying pos=${player.currentPosition} buffered=${player.bufferedPosition} " +
                    "sincePrepare=${SystemClock.elapsedRealtime() - prepareAtMs}ms",
            )
            emitStatus()
            syncTicker()
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            val w = videoSize.width
            val h = videoSize.height
            Log.i("qingyuPlayer", "videoSize id=$playerId ${videoSize.width}x${videoSize.height}")
            if (w > 0 && h > 0) {
                videoWidth = w
                videoHeight = h
                applySurfaceSize(w, h)
            }
            emitStatus()
        }

        override fun onPlayerError(error: PlaybackException) {
            Log.e(
                "qingyuPlayer",
                "player error id=$playerId code=${error.errorCodeName} msg=${error.message} cause=${error.cause}",
            )
            host.emitEvent(
                mapOf(
                    "type" to "error",
                    "playerId" to playerId,
                    "textureId" to textureId,
                    "message" to (error.message ?: "播放失败"),
                ),
            )
        }
    }

    init {
        try {
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    if (!disposed) attachSurface()
                }

                override fun onSurfaceDestroyed() {
                    if (disposed) return
                    player.clearVideoSurface()
                    surface = null
                }
            })
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "setCallback failed: ${t.message}")
        }
        player.addListener(listener)
        // 诊断：记录选中音视频解码格式与首帧渲染，用于排查“有声音没画面”。
        try {
            player.addAnalyticsListener(object : AnalyticsListener {
                override fun onVideoInputFormatChanged(
                    eventTime: AnalyticsListener.EventTime,
                    format: Format,
                    decoderReuseEvaluation: DecoderReuseEvaluation?,
                ) {
                    Log.i(
                        "qingyuPlayer",
                        "videoFormat id=$playerId mime=${format.sampleMimeType} codec=${format.codecs} " +
                            "${format.width}x${format.height} fps=${format.frameRate} bw=${format.bitrate} color=${format.colorInfo?.colorSpace}",
                    )
                }

                override fun onAudioInputFormatChanged(
                    eventTime: AnalyticsListener.EventTime,
                    format: Format,
                    decoderReuseEvaluation: DecoderReuseEvaluation?,
                ) {
                    Log.i("qingyuPlayer", "audioFormat id=$playerId mime=${format.sampleMimeType} codec=${format.codecs}")
                }

                override fun onRenderedFirstFrame(
                    eventTime: AnalyticsListener.EventTime,
                    output: Any,
                    renderTimeMs: Long,
                ) {
                    val elapsed = SystemClock.elapsedRealtime() - prepareAtMs
                    if (!firstFrameLogged) {
                        firstFrameLogged = true
                        Log.i(
                            "qingyuPlayer",
                            "firstFrame id=$playerId afterPrepare=${elapsed}ms pos=${player.currentPosition} buffered=${player.bufferedPosition}",
                        )
                    } else {
                        Log.i("qingyuPlayer", "firstFrame id=$playerId again afterPrepare=${elapsed}ms")
                    }
                }

                override fun onLoadStarted(
                    eventTime: AnalyticsListener.EventTime,
                    loadEventInfo: LoadEventInfo,
                    mediaLoadData: MediaLoadData,
                ) {
                    Log.i(
                        "qingyuPlayer",
                        "loadStart id=$playerId type=${mediaLoadData.dataType} uri=${loadEventInfo.uri}",
                    )
                }

                override fun onLoadCompleted(
                    eventTime: AnalyticsListener.EventTime,
                    loadEventInfo: LoadEventInfo,
                    mediaLoadData: MediaLoadData,
                ) {
                    Log.i(
                        "qingyuPlayer",
                        "loadDone id=$playerId ms=${loadEventInfo.loadDurationMs} bytes=${loadEventInfo.bytesLoaded} " +
                            "type=${mediaLoadData.dataType} elapsed=${SystemClock.elapsedRealtime() - prepareAtMs}ms",
                    )
                }

                override fun onDownstreamFormatChanged(
                    eventTime: AnalyticsListener.EventTime,
                    mediaLoadData: MediaLoadData,
                ) {
                    val f = mediaLoadData.trackFormat
                    Log.i(
                        "qingyuPlayer",
                        "downstreamFormat id=$playerId type=${mediaLoadData.dataType} " +
                            "mime=${f?.sampleMimeType} ${f?.width}x${f?.height} fps=${f?.frameRate} bw=${f?.bitrate} " +
                            "elapsed=${SystemClock.elapsedRealtime() - prepareAtMs}ms",
                    )
                }
            })
        } catch (_: Throwable) {
        }
    }

    fun currentPositionMs(): Long = try {
        player.currentPosition.coerceAtLeast(0L)
    } catch (_: Throwable) {
        0L
    }

    fun isPlayingNow(): Boolean = try {
        player.isPlaying
    } catch (_: Throwable) {
        false
    }

    /** 预加载或播放：autoPlay=false 时 prepare 后停在首帧等待 play()。 */
    fun prepare(url: String, autoPlay: Boolean, widthHint: Int, heightHint: Int) {
        hasMedia = true
        currentUrl = url
        prepareAtMs = SystemClock.elapsedRealtime()
        firstFrameLogged = false
        if (widthHint > 0 && heightHint > 0) {
            videoWidth = widthHint
            videoHeight = heightHint
            applySurfaceSize(widthHint, heightHint)
        } else if (surfaceWidth == 0) {
            applySurfaceSize(720, 1280)
        }
        // 每次准备新媒体都强制重新绑定视频表面：避免复用播放器时旧表面失效出现“有声音没画面”。
        try {
            player.clearVideoSurface()
        } catch (_: Throwable) {
        }
        surface = null
        attachSurface()
        player.setMediaItem(MediaItem.fromUri(url))
        player.prepare()
        player.playWhenReady = autoPlay
        Log.i("qingyuPlayer", "prepare id=$playerId autoPlay=$autoPlay size=${surfaceWidth}x${surfaceHeight} url=${url.take(80)}")
    }

    fun play() {
        if (!hasMedia) return
        player.play()
    }

    fun pause() {
        player.pause()
    }

    fun seekTo(positionMs: Long) {
        player.seekTo(positionMs.coerceAtLeast(0L))
    }

    fun setSpeed(rate: Float) {
        try {
            player.setPlaybackSpeed(rate.coerceIn(0.25f, 4.0f))
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "setSpeed failed: ${t.message}")
        }
    }

    fun setLoop(loop: Boolean) {
        player.repeatMode = if (loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
    }

    private fun applySurfaceSize(w: Int, h: Int) {
        val shortSide = min(w, h).toFloat()
        if (shortSide <= 0f) return
        val scale = if (shortSide > 720f) 720f / shortSide else 1f
        val sw = max(2, (w * scale).roundToInt())
        val sh = max(2, (h * scale).roundToInt())
        if (sw == surfaceWidth && sh == surfaceHeight) return
        surfaceWidth = sw
        surfaceHeight = sh
        try {
            producer.setSize(sw, sh)
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "setSize failed: ${t.message}")
        }
        // 纹理尺寸变化后表面可能被重建：强制重新绑一次，避免画面不渲染（只剩声音）。
        surface = null
        attachSurface()
    }

    private fun attachSurface() {
        if (disposed) return
        if (surfaceWidth == 0 || surfaceHeight == 0) {
            surfaceWidth = 720
            surfaceHeight = 1280
            try {
                producer.setSize(surfaceWidth, surfaceHeight)
            } catch (_: Throwable) {
            }
        }
        val s = try {
            producer.surface
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "getSurface failed: ${t.message}")
            null
        } ?: return
        if (surface === s) return
        surface = s
        player.setVideoSurface(s)
    }

    private fun emitStatus() {
        val state = when (player.playbackState) {
            Player.STATE_IDLE -> "idle"
            Player.STATE_BUFFERING -> "buffering"
            Player.STATE_READY -> "ready"
            Player.STATE_ENDED -> "ended"
            else -> "idle"
        }
        host.emitEvent(
            mapOf(
                "type" to "status",
                "playerId" to playerId,
                "textureId" to textureId,
                "state" to state,
                "buffering" to (player.playbackState == Player.STATE_BUFFERING),
                "isPlaying" to player.isPlaying,
                "positionMs" to player.currentPosition,
                "durationMs" to player.duration.coerceAtLeast(0L),
                "videoWidth" to videoWidth,
                "videoHeight" to videoHeight,
            ),
        )
    }

    private fun syncTicker() {
        positionTicker?.let(handler::removeCallbacks)
        positionTicker = null
        if (disposed || !player.isPlaying) return
        val ticker = object : Runnable {
            override fun run() {
                if (disposed) return
                host.emitEvent(
                    mapOf(
                        "type" to "position",
                        "playerId" to playerId,
                        "textureId" to textureId,
                        "positionMs" to player.currentPosition,
                        "durationMs" to player.duration.coerceAtLeast(0L),
                    ),
                )
                handler.postDelayed(this, POSITION_INTERVAL_MS)
            }
        }
        positionTicker = ticker
        handler.post(ticker)
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        positionTicker?.let(handler::removeCallbacks)
        positionTicker = null
        try {
            player.removeListener(listener)
            player.clearVideoSurface()
            player.release()
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "release failed: ${t.message}")
        }
        try {
            producer.release()
        } catch (t: Throwable) {
            Log.w("qingyuPlayer", "producer release failed: ${t.message}")
        }
        surface = null
        host.onPlayerDisposed(playerId)
    }

    private companion object {
        const val POSITION_INTERVAL_MS = 200L
    }
}
