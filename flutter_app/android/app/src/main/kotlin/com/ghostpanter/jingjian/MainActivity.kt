package com.ghostpanter.jingjian

import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import kotlin.system.exitProcess

class MainActivity : FlutterActivity() {
    private var unsupportedRuntime = false
    private var unsupportedDialogShowing = false
    private var incomingSink: EventChannel.EventSink? = null
    private var pendingIncoming: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        unsupportedRuntime = try {
            UnsupportedRuntime.isUnsupported(this)
        } catch (_: Throwable) {
            false
        }
        super.onCreate(savedInstanceState)
        if (unsupportedRuntime) {
            showUnsupportedDialog()
            return
        }
        captureIncoming(intent, consume = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (unsupportedRuntime) return
        captureIncoming(intent, consume = true)
    }

    override fun onResume() {
        super.onResume()
        if (unsupportedRuntime && !unsupportedDialogShowing && !isFinishing) {
            showUnsupportedDialog()
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (unsupportedRuntime) {
            return
        }
        @Suppress("DEPRECATION")
        super.onBackPressed()
    }

    private fun showUnsupportedDialog() {
        if (isFinishing || unsupportedDialogShowing) return
        unsupportedDialogShowing = true
        AlertDialog.Builder(this)
            .setTitle("暂不支持此运行环境")
            .setMessage("静笺暂不支持此运行环境，应用将退出。")
            .setCancelable(false)
            .setPositiveButton("退出") { _, _ ->
                exitApp()
            }
            .show()
    }

    private fun exitApp() {
        try {
            finishAndRemoveTask()
        } catch (_: Throwable) {
            try {
                finish()
            } catch (_: Throwable) {
                // ignore
            }
        }
        exitProcess(0)
    }


    private fun maybeRequestNotifPermission() {
        if (android.os.Build.VERSION.SDK_INT < 33) return
        if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) ==
            android.content.pm.PackageManager.PERMISSION_GRANTED) return
        try {
            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1862)
        } catch (_: Throwable) {
        }
    }

    private fun captureIncoming(intent: Intent?, consume: Boolean) {
        val payload = IncomingOpen.describe(intent) ?: return
        val map = payload.toMap()
        if (consume) IncomingOpen.consume(intent)
        val sink = incomingSink
        if (sink != null) {
            sink.success(map)
            if (!consume) IncomingOpen.consume(intent)
        } else {
            pendingIncoming = map
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (unsupportedRuntime) return

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jingjian/legacy").setMethodCallHandler { call, result ->
            when (call.method) {
                "hasLegacy" -> result.success(LegacyExporter.hasLegacy(this))
                "export" -> LegacyExporter(this).run { out, err ->
                    if (err != null) result.error("legacy", err, null) else result.success(out)
                }
                "openTtsSettings" -> {
                    val ok = try {
                        startActivity(
                            android.content.Intent("com.android.settings.TTS_SETTINGS")
                                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                        )
                        true
                    } catch (e: Exception) {
                        try {
                            startActivity(
                                android.content.Intent(android.provider.Settings.ACTION_SETTINGS)
                                    .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK),
                            )
                            true
                        } catch (e2: Exception) {
                            false
                        }
                    }
                    result.success(ok)
                }
                else -> result.notImplemented()
            }
        }


        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jingjian/tts").setMethodCallHandler { call, result ->
            when (call.method) {
                "startKeepAlive" -> {
                    val title = call.argument<String>("title") ?: ""
                    try {
                        maybeRequestNotifPermission()
                        TtsKeepAliveService.start(this, title)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("tts", e.message, null)
                    }
                }
                "updateKeepAlive" -> {
                    val title = call.argument<String>("title") ?: ""
                    try {
                        TtsKeepAliveService.update(this, title)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("tts", e.message, null)
                    }
                }
                "stopKeepAlive" -> {
                    try {
                        TtsKeepAliveService.stop(this)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("tts", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        TtsBridge.onStopFromNotification = {
            runOnUiThread {
                try {
                    MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jingjian/tts")
                        .invokeMethod("stopFromNotification", null)
                } catch (_: Throwable) {
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jingjian/incoming").setMethodCallHandler { call, result ->
            when (call.method) {
                "consumeLaunch" -> {
                    val pending = pendingIncoming
                    pendingIncoming = null
                    if (pending != null) {
                        IncomingOpen.consume(intent)
                        result.success(pending)
                    } else {
                        val live = IncomingOpen.describe(intent)
                        if (live != null) {
                            IncomingOpen.consume(intent)
                            result.success(live.toMap())
                        } else {
                            result.success(null)
                        }
                    }
                }
                "readUri" -> {
                    val uri = call.argument<String>("uri")
                    if (uri.isNullOrBlank()) {
                        result.error("missing", "缺少文件", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val name = call.argument<String>("name")
                        result.success(IncomingOpen.readBytes(this, uri, name))
                    } catch (e: Exception) {
                        result.error("read", e.message ?: "无法读取文件", null)
                    }
                }
                "stageUri" -> {
                    val uri = call.argument<String>("uri")
                    if (uri.isNullOrBlank()) {
                        result.error("missing", "缺少文件", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val name = call.argument<String>("name")
                        result.success(IncomingOpen.stageToCache(this, uri, name))
                    } catch (e: Exception) {
                        result.error("stage", e.message ?: "无法读取文件", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "jingjian/incoming/events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    incomingSink = events
                    val pending = pendingIncoming
                    if (pending != null && events != null) {
                        pendingIncoming = null
                        IncomingOpen.consume(intent)
                        events.success(pending)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    incomingSink = null
                }
            })
    }
}
