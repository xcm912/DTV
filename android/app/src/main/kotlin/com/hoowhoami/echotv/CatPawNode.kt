package com.hoowhoami.echotv

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

object CatPawNode {
    private var started = false
    private external fun startNode(args: Array<String>): Int

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "dtv/catpaw_node").setMethodCallHandler { call, result ->
            if (call.method != "start") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val args = call.argument<List<String>>("args")
            if (args == null || args.size != 4) {
                result.error("arguments", "Node.js 启动参数无效", null)
                return@setMethodCallHandler
            }
            synchronized(this) {
                if (!started) {
                    try {
                        System.loadLibrary("node")
                        System.loadLibrary("dtv_catpaw_node")
                        started = true
                        Thread(null, { startNode(args.toTypedArray()) }, "DTV-CatPaw-Node", 8L * 1024 * 1024).start()
                    } catch (error: Throwable) {
                        started = false
                        result.error("runtime", "Node.js 运行库未打包：${error.message}", null)
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            }
        }
    }
}
