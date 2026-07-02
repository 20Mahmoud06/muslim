package com.mahmoudSafa.muslim

import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : AudioServiceActivity() {
    private var nativeLocationHandler: NativeLocationHandler? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        nativeLocationHandler = NativeLocationHandler(this)
        nativeLocationHandler?.register(flutterEngine)
    }

    override fun onDestroy() {
        nativeLocationHandler = null
        super.onDestroy()
    }
}