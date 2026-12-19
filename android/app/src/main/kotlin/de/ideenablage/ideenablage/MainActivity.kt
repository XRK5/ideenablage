package de.ideenablage.ideenablage

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Nimmt Schnell-Notizen (Widget) und „Teilen mit“ entgegen und reicht sie an die App weiter.
 */
class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pending: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ideenablage/intent").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "takePending") {
                    result.success(pending)
                    pending = null
                } else {
                    result.notImplemented()
                }
            }
        }
        // Wecker: nur solange er klingelt, darf die App über dem Sperrbildschirm erscheinen.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ideenablage/alarm").setMethodCallHandler { call, result ->
            if (call.method == "showOnLockScreen") {
                showOnLockScreen(call.arguments as? Boolean ?: false)
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ideenablage/widget").setMethodCallHandler { call, result ->
            if (call.method == "updateToday") {
                TodayWidget.save(applicationContext, call.arguments as? String ?: "{}")
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        // Update aus der App: APK an den Installer geben und die alte Version ganz schließen.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ideenablage/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> result.success(
                    Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
                )
                "allowInstall" -> {
                    // Einstellung „Unbekannte Apps installieren“ für diese App öffnen.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        )
                    }
                    result.success(null)
                }
                "installApk" -> {
                    try {
                        installApk(File(call.arguments as String))
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("install", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        pending = readIntent(intent)
        if (isAlarmIntent(intent)) showOnLockScreen(true)
    }

    /**
     * Öffnet den Paket-Installer für [apk] in einer eigenen Aufgabe und schließt diese App samt
     * Eintrag in den „Zuletzt verwendet“-Apps. Sonst bleibt dort die alte Version stehen,
     * und „Öffnen“ im Installer startet die neue Version daneben.
     */
    private fun installApk(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val install = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(install)
        finishAndRemoveTask()
    }

    /** Vom Wecker (Vollbild-Benachrichtigung) geöffnet? */
    private fun isAlarmIntent(intent: Intent?): Boolean =
        intent?.action == "SELECT_NOTIFICATION" && (intent.getStringExtra("payload") ?: "").contains("\"alarm\"")

    @Suppress("DEPRECATION")
    private fun showOnLockScreen(on: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(on)
            setTurnScreenOn(on)
        } else {
            val flags = android.view.WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                android.view.WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (on) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (isAlarmIntent(intent)) showOnLockScreen(true)
        val data = readIntent(intent) ?: return
        val ch = channel
        if (ch == null) {
            pending = data
        } else {
            ch.invokeMethod("onIntent", data)
        }
    }

    private fun readIntent(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        // Nach einem Neustart aus dem Verlauf nicht erneut auswerten
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return when (intent.action) {
            QuickNoteWidget.ACTION_QUICK_NOTE -> mapOf("type" to "quick")
            TodayWidget.ACTION_OPEN_DAY -> mapOf("type" to "day", "day" to intent.getStringExtra(TodayWidget.EXTRA_DAY))
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                val uris = mutableListOf<Uri>()
                if (intent.action == Intent.ACTION_SEND) {
                    streamExtra(intent)?.let { uris.add(it) }
                } else {
                    streamListExtra(intent)?.let { uris.addAll(it) }
                }
                val files = uris.mapNotNull { copyToCache(it) }
                mapOf(
                    "type" to "share",
                    "text" to intent.getStringExtra(Intent.EXTRA_TEXT),
                    "subject" to intent.getStringExtra(Intent.EXTRA_SUBJECT),
                    "files" to files,
                )
            }
            else -> null
        }.also {
            // Nur einmal auswerten
            if (it != null) intent.action = Intent.ACTION_MAIN
        }
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamListExtra(intent: Intent): List<Uri>? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)

    /** Kopiert eine geteilte Datei in den Cache, damit die App sie wie eine normale Datei übernehmen kann. */
    private fun copyToCache(uri: Uri): String? = try {
        var name = "Datei"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) name = c.getString(0)
        }
        if (name == "Datei") uri.lastPathSegment?.let { name = it.substringAfterLast('/') }
        name = name.replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val dir = File(cacheDir, "shared/${System.nanoTime()}").apply { mkdirs() }
        val target = File(dir, name)
        contentResolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { input.copyTo(it) }
        } ?: throw IllegalStateException("leer")
        target.absolutePath
    } catch (e: Exception) {
        null
    }
}
