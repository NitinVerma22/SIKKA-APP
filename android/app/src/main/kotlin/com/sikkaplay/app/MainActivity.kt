package com.sikkaplay.app

import android.os.Bundle
import android.provider.Settings
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import com.adscalex.sdk.AdScaleX

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.sikkaplay.app/device_info"
    private val ADSCALEX_CHANNEL = "sikkaplay/adscalex"

    private var adScaleXInitialized = false
    private var initializedUserId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getAndroidId") {
                val androidId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
                result.success(androidId)
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ADSCALEX_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "openOfferwall") {
                val userId = call.argument<String>("userId")
                val appKey = call.argument<String>("appKey")

                if (userId.isNullOrEmpty() || appKey.isNullOrEmpty()) {
                    result.error("INVALID_ARGS", "User ID or App Key cannot be null or empty", null)
                    return@setMethodCallHandler
                }

                try {
                    if (!adScaleXInitialized || initializedUserId != userId) {
                        AdScaleX.init(
                            context = applicationContext,
                            appKey = appKey,
                            userId = userId
                        )
                        adScaleXInitialized = true
                        initializedUserId = userId
                    }

                    AdScaleX.showOfferwall(this)
                    result.success(mapOf("success" to true))
                } catch (e: Exception) {
                    result.error("ADSCALEX_ERROR", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
