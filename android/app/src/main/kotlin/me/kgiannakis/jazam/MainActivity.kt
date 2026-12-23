package me.kgiannakis.jazam

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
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
    }
}
