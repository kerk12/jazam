package me.kgiannakis.jazam

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        /** Opens the app listening. The Quick Settings tile and the shortcut on the app icon send it. */
        const val LISTEN = "me.kgiannakis.jazam.LISTEN"
    }

    private var listenAsked = false
    private var launch: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // An app that Android restores, or that is opened again from Recents, still has the old
        // intent. Only a fresh tap means listen.
        listenAsked = savedInstanceState == null && asksToListen(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (!asksToListen(intent)) return
        listenAsked = true
        launch?.invokeMethod("listen", null)
    }

    private fun asksToListen(intent: Intent?) =
        intent?.action == LISTEN && (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Called from lib/app/mic.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "me.kgiannakis.jazam/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "asksForMicrophone" ->
                        result.success(shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO))
                    "openSettings" -> {
                        val page = Uri.fromParts("package", packageName, null)
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, page))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Called from lib/app/launch.dart. Dart takes the request when it starts and each time it
        // is told of one, so a request made before Dart was ready still counts, and only once.
        launch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "me.kgiannakis.jazam/launch").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeListen" -> {
                        result.success(listenAsked)
                        listenAsked = false
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }
}
