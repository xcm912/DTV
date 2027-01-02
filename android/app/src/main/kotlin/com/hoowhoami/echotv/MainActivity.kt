package com.hoowhoami.echotv

import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File
import android.Manifest
import android.content.pm.PackageManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Bundle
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

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // All Android (TV/phone/tablet): hardware volume keys
        // adjust the system media stream — the single volume the
        // player, slider and gesture all share (Jason 1.1.61
        // 移动端音量同步) — instead of the default stream.
        volumeControlStream = AudioManager.STREAM_MUSIC
    }

    private fun isTvDevice(): Boolean {
        val mode = resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK
        // Cheap boxes often skip uiMode/Leanback but still have no
        // touchscreen; phones and tablets always report one, so
        // "no touch + a TV-sized screen" is a safe box signal.
        val noTouchscreen = !packageManager.hasSystemFeature(
            PackageManager.FEATURE_TOUCHSCREEN)
        val tvSized = resources.configuration.smallestScreenWidthDp >= 540
        return mode == Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            packageManager.hasSystemFeature("android.hardware.type.television") ||
            (noTouchscreen && tvSized)
    }

    private fun audioManager(): AudioManager =
        getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private fun volumeState(): Map<String, Any> {
        val audio = audioManager()
        val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            .coerceAtLeast(1)
        val current = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        val muted = Build.VERSION.SDK_INT >= 23 &&
            audio.isStreamMute(AudioManager.STREAM_MUSIC)
        return mapOf(
            "volume" to current.toDouble() / max,
            "muted" to muted,
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CatPawNode.register(flutterEngine.dartExecutor.binaryMessenger)
        HikerEvalClient.register(this, flutterEngine.dartExecutor.binaryMessenger)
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
                // Dart calls the volume methods on every Android
                // device (TV/phone/tablet system-volume sync), so
                // they are not gated on isTvDevice() here.
                when (call.method) {
                    "isTv" -> result.success(isTvDevice())
                    "getVolume" -> result.success(volumeState())
                    "adjustVolume" -> {
                        val audio = audioManager()
                        val direction = call.argument<Int>("direction") ?: 0
                        val adjust = when {
                            direction > 0 -> AudioManager.ADJUST_RAISE
                            direction < 0 -> AudioManager.ADJUST_LOWER
                            Build.VERSION.SDK_INT >= 23 ->
                                AudioManager.ADJUST_TOGGLE_MUTE
                            else -> AudioManager.ADJUST_SAME
                        }
                        audio.adjustStreamVolume(
                            AudioManager.STREAM_MUSIC, adjust, 0)
                        result.success(volumeState())
                    }
                    "setVolume" -> {
                        val audio = audioManager()
                        val fraction = (call.argument<Double>("volume") ?: 0.0)
                            .coerceIn(0.0, 1.0)
                        val max = audio.getStreamMaxVolume(
                            AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        if (fraction > 0 && Build.VERSION.SDK_INT >= 23 &&
                            audio.isStreamMute(AudioManager.STREAM_MUSIC)) {
                            audio.adjustStreamVolume(
                                AudioManager.STREAM_MUSIC,
                                AudioManager.ADJUST_UNMUTE, 0)
                        }
                        audio.setStreamVolume(
                            AudioManager.STREAM_MUSIC,
                            kotlin.math.round(fraction * max).toInt()
                                .coerceIn(0, max), 0)
                        result.success(volumeState())
                    }
                    "ensureSpeaker" -> {
                        // Bili音乐息屏/切后台后声音跑到听筒
                        // (Jason 1.1.87): something (WebView /
                        // another app) left the audio mode in
                        // communication, which routes media to
                        // the earpiece. Force normal media mode,
                        // speaker on, and media audio focus.
                        val audio = audioManager()
                        runCatching {
                            audio.mode = AudioManager.MODE_NORMAL
                            @Suppress("DEPRECATION")
                            audio.isSpeakerphoneOn = true
                            if (Build.VERSION.SDK_INT >= 26) {
                                val request = AudioFocusRequest.Builder(
                                    AudioManager.AUDIOFOCUS_GAIN)
                                    .setAudioAttributes(AudioAttributes.Builder()
                                        .setUsage(AudioAttributes.USAGE_MEDIA)
                                        .setContentType(
                                            AudioAttributes.CONTENT_TYPE_MUSIC)
                                        .build())
                                    .build()
                                audio.requestAudioFocus(request)
                            } else {
                                @Suppress("DEPRECATION")
                                audio.requestAudioFocus(null,
                                    AudioManager.STREAM_MUSIC,
                                    AudioManager.AUDIOFOCUS_GAIN)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // In-app update: hand a downloaded APK to the system installer
        // (overlay install; fixed signing keeps data). Android 8+ needs
        // the per-app "install unknown apps" grant first.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dtv/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstall" -> result.success(
                        Build.VERSION.SDK_INT < 26 ||
                            packageManager.canRequestPackageInstalls())
                    "openInstallSettings" -> {
                        if (Build.VERSION.SDK_INT >= 26) {
                            runCatching {
                                startActivity(Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")))
                            }
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("no_path", "missing apk path", null)
                        } else {
                            runCatching {
                                val uri = FileProvider.getUriForFile(
                                    this, "$packageName.fileprovider", File(path))
                                startActivity(Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri,
                                        "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                })
                            }.onSuccess { result.success(true) }
                                .onFailure { result.error("install_failed", it.message, null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        // TV in-app file browser storage permission (older Android TV).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dtv/file_import")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestStoragePermission" -> {
                        val granted = Build.VERSION.SDK_INT > 32 ||
                            ContextCompat.checkSelfPermission(
                                this, Manifest.permission.READ_EXTERNAL_STORAGE) ==
                                PackageManager.PERMISSION_GRANTED
                        if (!granted) {
                            runCatching {
                                ActivityCompat.requestPermissions(
                                    this,
                                    arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE),
                                    4107)
                            }
                        }
                        result.success(granted)
                    }
                    else -> result.notImplemented()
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
