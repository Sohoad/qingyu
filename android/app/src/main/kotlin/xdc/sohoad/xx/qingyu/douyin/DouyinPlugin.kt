package xdc.sohoad.xx.qingyu.douyin

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** 抖音数据层桥：mydv/douyin（cookie 存取 + 推荐流拉取）。 */
class DouyinPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private var channel: MethodChannel? = null
    private var client: DouyinClient? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        client = DouyinClient(binding.applicationContext)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        client = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val c = client
        when (call.method) {
            "setCookie" -> {
                c?.cookie = call.argument<String>("cookie") ?: ""
                result.success(null)
            }
            "getCookie" -> result.success(c?.cookie ?: "")
            "fetchFeed" -> {
                val count = call.argument<Int>("count") ?: 18
                val refreshIndex = call.argument<Int>("refreshIndex") ?: 1
                val cursor = call.argument<String>("cursor") ?: "0"
                c?.fetchFeed(count, refreshIndex, cursor) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("FEED_FAILED", it.message ?: "请求失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchComments" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val cursor = call.argument<Int>("cursor") ?: 0
                val count = call.argument<Int>("count") ?: 20
                c?.fetchComments(awemeId, cursor, count) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("COMMENTS_FAILED", it.message ?: "评论获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchReplies" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val commentId = call.argument<String>("commentId") ?: ""
                val cursor = call.argument<Int>("cursor") ?: 0
                val count = call.argument<Int>("count") ?: 10
                c?.fetchReplies(awemeId, commentId, cursor, count) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("REPLIES_FAILED", it.message ?: "回复获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "dislikeAweme" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                c?.dislikeAweme(awemeId) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DISLIKE_FAILED", it.message ?: "操作失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "diggAweme" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val digg = call.argument<Boolean>("digg") ?: true
                c?.diggAweme(awemeId, digg) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DIGG_FAILED", it.message ?: "点赞失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "publishComment" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val text = call.argument<String>("text") ?: ""
                val replyId = call.argument<String>("replyId") ?: ""
                val replyToReplyId = call.argument<String>("replyToReplyId") ?: ""
                c?.publishComment(awemeId, text, replyId, replyToReplyId) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("COMMENT_FAILED", it.message ?: "评论失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "diggComment" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val commentId = call.argument<String>("commentId") ?: ""
                val digg = call.argument<Boolean>("digg") ?: true
                c?.diggComment(awemeId, commentId, digg) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DIGG_C_FAILED", it.message ?: "评论点赞失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchEmojiList" -> {
                c?.fetchEmojiList { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("EMOJI_FAILED", it.message ?: "表情获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchAwemeDetail" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                c?.fetchAwemeDetail(awemeId) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DETAIL_FAILED", it.message ?: "作品详情获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "fetchDanmaku" -> {
                val awemeId = call.argument<String>("awemeId") ?: ""
                val durationMs = call.argument<Number>("durationMs")?.toLong() ?: 0L
                c?.fetchDanmaku(awemeId, durationMs) { res ->
                    res.fold(
                        onSuccess = { result.success(it) },
                        onFailure = { result.error("DANMAKU_FAILED", it.message ?: "弹幕获取失败", null) },
                    )
                } ?: result.error("NO_CLIENT", "client 未初始化", null)
            }
            "probeFeed" -> {
                c?.probeFeed(call.argument<String>("awemeId") ?: "")
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    companion object {
        const val CHANNEL = "mydv/douyin"
    }
}
