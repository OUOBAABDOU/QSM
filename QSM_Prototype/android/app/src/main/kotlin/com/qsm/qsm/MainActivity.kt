package com.qsm.qsm

import android.Manifest
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        FlutterEngineCache.getInstance().get(mobileHostEngine)

    override fun shouldDestroyEngineWithHost(): Boolean = MobileHotspotService.active == null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (shouldDestroyEngineWithHost()) FlutterEngineCache.getInstance().remove(mobileHostEngine)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        FlutterEngineCache.getInstance().put(mobileHostEngine, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "qsm/share")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "text" -> {
                            val text = call.arguments as? String
                            if (text.isNullOrBlank()) {
                                result.error("SHARE", "Le texte à partager est vide.", null)
                            } else {
                                val send = Intent(Intent.ACTION_SEND).apply {
                                    type = "text/plain"
                                    putExtra(Intent.EXTRA_TEXT, text)
                                }
                                startActivity(Intent.createChooser(send, "Partager"))
                                result.success(null)
                            }
                        }
                        "pdf" -> {
                            val args = call.arguments as? Map<*, *>
                            val bytes = args?.get("bytes") as? ByteArray
                            val requestedName = args?.get("fileName") as? String
                            if (bytes == null || bytes.isEmpty() || requestedName.isNullOrBlank()) {
                                result.error("SHARE", "Le PDF à partager est vide ou invalide.", null)
                            } else {
                                val safeName = requestedName
                                    .substringAfterLast('/')
                                    .substringAfterLast('\\')
                                    .replace(Regex("[^A-Za-z0-9._-]"), "_")
                                    .let { if (it.endsWith(".pdf", ignoreCase = true)) it else "$it.pdf" }
                                val directory = java.io.File(cacheDir, "qsm-share")
                                directory.mkdirs()
                                directory.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - 86_400_000L }
                                    ?.forEach { it.delete() }
                                val file = java.io.File(directory, "${System.currentTimeMillis()}-$safeName")
                                file.writeBytes(bytes)
                                val uri: Uri = FileProvider.getUriForFile(
                                    this,
                                    "$packageName.qsm.files",
                                    file,
                                )
                                val send = Intent(Intent.ACTION_SEND).apply {
                                    type = "application/pdf"
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    clipData = ClipData.newUri(contentResolver, safeName, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                startActivity(Intent.createChooser(send, "Partager le PDF"))
                                result.success(null)
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("SHARE", "Le partage est indisponible.", error.message)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mobileHostChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> startHotspot(result)
                    "status" -> result.success(MobileHotspotService.active)
                    "stop" -> {
                        stopService(Intent(this, MobileHotspotService::class.java))
                        result.success(null)
                    }
                    "identity" -> {
                        val context = applicationContext
                        thread(name = "QSM Host Identity") {
                            val identity = runCatching { MobileStoreIdentity.read(context) }
                            runOnUiThread {
                                identity.onSuccess { result.success(it) }.onFailure {
                                    result.error("HOST_IDENTITY", "L’identité sécurisée de l’hôte est indisponible.", null)
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.error("HOTSPOT", "Le point d’accès local demande Android 8 ou plus récent.", null)
            return
        }
        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.NEARBY_WIFI_DEVICES
        } else {
            Manifest.permission.ACCESS_FINE_LOCATION
        }
        if (checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED) {
            MobileHotspotService.start(this, result)
        } else if (permissionResult == null) {
            permissionResult = result
            val permissions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                arrayOf(permission)
            } else {
                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, permission)
            }
            requestPermissions(permissions, hotspotRequest)
        } else {
            result.error("HOTSPOT", "Une autorisation est déjà en cours.", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != hotspotRequest) return
        val result = permissionResult ?: return
        permissionResult = null
        if (grantResults.lastOrNull() == PackageManager.PERMISSION_GRANTED) {
            MobileHotspotService.start(this, result)
        } else {
            result.error("HOTSPOT", "Autorise les appareils à proximité ou la localisation pour créer le point d’accès.", null)
        }
    }

    companion object {
        private const val hotspotRequest = 8742
    }
}
