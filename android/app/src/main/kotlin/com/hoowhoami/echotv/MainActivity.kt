package com.hoowhoami.echotv

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.speech.tts.TextToSpeech
import android.util.LongSparseArray
import android.util.Rational
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.videoplayer.VideoPlayer
import io.flutter.plugins.videoplayer.VideoPlayerPlugin

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class MainActivity : FlutterActivity() {
    private var speech: TextToSpeech? = null
    private var speechReady = false
    private var pendingSpeech: String? = null
    private var deviceChannel: MethodChannel? = null
    private val playersField by lazy {
        runCatching {
            VideoPlayerPlugin::class.java.getDeclaredField("videoPlayers").apply { isAccessible = true }
        }.getOrNull()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CatPawNode.register(flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dtv/iduanju_cookies")
            .setMethodCallHandler { call, result ->
                val urls = call.argument<List<String>>("urls") ?: emptyList()
                val manager = android.webkit.CookieManager.getInstance()
                when (call.method) {
                    "cookies" -> {
                        val rows = urls.flatMap { address ->
                            val uri = android.net.Uri.parse(address)
                            (manager.getCookie(address) ?: "").split(";").mapNotNull { raw ->
                                val split = raw.indexOf('=')
                                if (split < 1) null else mapOf(
                                    "name" to raw.substring(0, split).trim(), "value" to raw.substring(split + 1),
                                    "domain" to (uri.host ?: ""), "path" to "/", "hostOnly" to true,
                                    "secure" to (uri.scheme == "https"), "expires" to -1)
                            }
                        }
                        result.success(rows.distinctBy { "${it["domain"]}:${it["name"]}" })
                    }
                    "clearCookies" -> {
                        val deletions = urls.flatMap { address ->
                            (manager.getCookie(address) ?: "").split(";").mapNotNull { raw ->
                                val name = raw.substringBefore('=').trim()
                                if (name.isEmpty()) null else address to name
                            }
                        }
                        var remaining = deletions.size
                        if (remaining == 0) result.success(null)
                        deletions.forEach { (address, name) ->
                            manager.setCookie(address, "$name=; Max-Age=0; Path=/") {
                                remaining--
                                if (remaining == 0) { manager.flush(); result.success(null) }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dtv/android_tv")
            .setMethodCallHandler { call, result ->
                if (call.method == "isTv") {
                    val mode = resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK
                    // Cheap boxes often skip uiMode/Leanback but still have
                    // no touchscreen; phones and tablets always report one,
                    // so "no touch + a TV-sized screen" is a safe box signal.
                    val noTouchscreen = !packageManager.hasSystemFeature(
                        PackageManager.FEATURE_TOUCHSCREEN)
                    val tvSized = resources.configuration.smallestScreenWidthDp >= 540
                    result.success(mode == Configuration.UI_MODE_TYPE_TELEVISION ||
                        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                        packageManager.hasSystemFeature("android.hardware.type.television") ||
                        (noTouchscreen && tvSized))
                } else {
                    result.notImplemented()
                }
            }
        deviceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dtv/iduanju_device")
        deviceChannel?.setMethodCallHandler { call, result -> handleDeviceCall(flutterEngine, call, result) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        deviceChannel?.setMethodCallHandler(null)
        deviceChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        pendingSpeech = null
        speech?.shutdown()
        speech = null
        super.onDestroy()
    }

    private fun player(engine: FlutterEngine, id: Long?): ExoPlayer? {
        val plugin = engine.plugins.get(VideoPlayerPlugin::class.java) ?: return null
        if (id == null) return null
        val players = playersField?.get(plugin) as? LongSparseArray<*>
        return (players?.get(id) as? VideoPlayer)?.exoPlayer
    }

    private fun handleDeviceCall(engine: FlutterEngine, call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pictureInPicture" -> {
                val supported = Build.VERSION.SDK_INT >= 26 &&
                    packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                val width = call.argument<Int>("width") ?: 16
                val height = (call.argument<Int>("height") ?: 9).coerceAtLeast(1)
                val ratio = (width.toDouble() / height).coerceIn(0.43, 2.32)
                val entered = if (supported && Build.VERSION.SDK_INT >= 26) runCatching {
                    enterPictureInPictureMode(PictureInPictureParams.Builder()
                        .setAspectRatio(Rational((ratio * 1000).toInt(), 1000)).build())
                }.getOrDefault(false) else false
                result.success(entered)
            }
            "inPictureInPicture" ->
                result.success(Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode)
            "stopPictureInPicture" -> result.success(null)
            "speak" -> {
                pendingSpeech = (call.arguments as? String)?.take(24000)
                if (speech == null) {
                    speech = TextToSpeech(this) { status ->
                        runOnUiThread {
                            speechReady = status == TextToSpeech.SUCCESS
                            if (speechReady) speakPending()
                        }
                    }
                } else if (speechReady) {
                    speakPending()
                }
                result.success(null)
            }
            "stopSpeech" -> {
                pendingSpeech = null
                speech?.stop()
                result.success(null)
            }
            "tracks", "selectTrack", "subtitle" -> {
                val video = player(engine, call.argument<Number>("player")?.toLong())
                val type = if (call.argument<String>("kind") == "audio") C.TRACK_TYPE_AUDIO else C.TRACK_TYPE_TEXT
                val groups = video?.currentTracks?.groups.orEmpty()
                when (call.method) {
                    "subtitle" -> result.success(video?.currentCues?.cues
                        ?.mapNotNull { it.text?.toString() }?.joinToString("\n").orEmpty())
                    "tracks" -> result.success(groups.flatMapIndexed { groupIndex, group ->
                        if (group.type != type) emptyList() else (0 until group.length)
                            .filter(group::isTrackSupported)
                            .map { index ->
                                val format = group.getTrackFormat(index)
                                mapOf("id" to "$groupIndex:$index",
                                    "label" to (format.label ?: format.language ?: "${groupIndex + 1}.${index + 1}"),
                                    "selected" to group.isTrackSelected(index))
                            }
                    })
                    else -> {
                        val id = call.argument<String>("id")
                        val indexes = id?.split(":")?.mapNotNull(String::toIntOrNull)
                        val group = indexes?.firstOrNull()?.let(groups::getOrNull)
                        val track = indexes?.getOrNull(1)
                        val parameters = video?.trackSelectionParameters?.buildUpon()
                        if (video != null && parameters != null) {
                            if (id == "off" && type == C.TRACK_TYPE_TEXT) {
                                parameters.clearOverridesOfType(type).setTrackTypeDisabled(type, true)
                            } else if (group?.type == type && track != null && track in 0 until group.length) {
                                parameters.setTrackTypeDisabled(type, false)
                                    .setOverrideForType(TrackSelectionOverride(group.mediaTrackGroup, track))
                            }
                            video.trackSelectionParameters = parameters.build()
                        }
                        result.success(null)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun speakPending() {
        val engine = speech ?: return
        val text = pendingSpeech ?: return
        pendingSpeech = null
        val limit = TextToSpeech.getMaxSpeechInputLength().coerceAtLeast(2)
        var start = 0
        while (start < text.length) {
            var end = (start + limit).coerceAtMost(text.length)
            if (end < text.length && text[end].isLowSurrogate()) end--
            engine.speak(text.substring(start, end),
                if (start == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD, null, "dtv-$start")
            start = end
        }
    }
}
