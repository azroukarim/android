package com.myiptvpro.myiptv_pro

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATE_CHANNEL = "streamplayer/update"
        private const val LICENSE_CHANNEL = "streamplayer/license"

        /** Boot properties some TV boxes use to publish their factory MAC. */
        private val BOOT_MAC_PROPS = listOf(
            "ro.boot.mac",
            "ro.boot.macaddr",
            "ro.boot.ethernetmac",
            "ro.boot.wifimacaddr",
            "ro.boot.wifi_mac",
            "persist.sys.mac",
            "ro.connsys.wifiaddr",
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a")
                    "cacheDir" -> result.success(cacheDir.absolutePath)
                    "canInstall" -> result.success(canInstallPackages())
                    "openInstallSettings" -> result.success(openInstallSettings())
                    "install" -> installApk(call.argument<String>("path"), result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LICENSE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "deviceInfo" -> result.success(deviceInfo())
                    else -> result.notImplemented()
                }
            }
    }

    private fun deviceInfo(): Map<String, Any?> {
        val androidId = try {
            Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
        } catch (e: Exception) {
            null
        }

        // Collect every hardware address we can see. `stable` keeps only the
        // globally-administered addresses (the factory MAC); Android 10+
        // randomises the Wi-Fi MAC, and such addresses change with every
        // network, so they must never be used as a licence key.
        val all = LinkedHashSet<String>()
        val stable = LinkedHashSet<String>()
        val ethernet = LinkedHashSet<String>()

        try {
            val interfaces = java.net.NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val nic = interfaces.nextElement()
                if (nic.isLoopback) continue
                val name = nic.name?.lowercase() ?: ""
                if (name == "lo" || name.startsWith("dummy")) continue
                var mac = formatMac(nic.hardwareAddress)
                if (mac == null) mac = readSysfsMac(name)
                if (mac == null) continue
                if (mac == "00:00:00:00:00:00" || mac == "02:00:00:00:00:00") continue
                all.add(mac)
                if (!isRandomisedMac(mac)) {
                    stable.add(mac)
                    if (name.startsWith("eth") || name.startsWith("en") ||
                        name.startsWith("usb") || name.startsWith("rndis")
                    ) {
                        ethernet.add(mac)
                    }
                }
            }
        } catch (e: Exception) {
            // Some Android versions hide the hardware address; ANDROID_ID is
            // returned as the fallback identifier in that case.
        }

        // A few TV boxes only publish their factory MAC through boot props.
        if (stable.isEmpty()) {
            for (prop in BOOT_MAC_PROPS) {
                val mac = normaliseMac(readSystemProperty(prop)) ?: continue
                if (isRandomisedMac(mac)) continue
                stable.add(mac)
                ethernet.add(mac)
            }
        }

        val orderedStable = (ethernet + stable).distinct()
        val orderedAll = (orderedStable + all.filter { it !in orderedStable }).distinct()

        return mapOf(
            "androidId" to androidId,
            "model" to Build.MODEL,
            "device" to Build.DEVICE,
            "manufacturer" to Build.MANUFACTURER,
            "macs" to orderedAll,
            "stableMacs" to orderedStable,
        )
    }

    private fun formatMac(bytes: ByteArray?): String? {
        if (bytes == null || bytes.size != 6) return null
        val builder = StringBuilder()
        for (byte in bytes) {
            if (builder.isNotEmpty()) builder.append(':')
            builder.append(String.format("%02X", byte))
        }
        return builder.toString()
    }

    /** True when the locally-administered bit is set (randomised MAC). */
    private fun isRandomisedMac(mac: String): Boolean {
        val first = mac.substring(0, 2).toIntOrNull(16) ?: return true
        return (first and 0x02) != 0
    }

    private fun readSysfsMac(interfaceName: String): String? {
        return try {
            val file = File("/sys/class/net/$interfaceName/address")
            if (!file.canRead()) return null
            normaliseMac(file.readText().trim())
        } catch (e: Exception) {
            null
        }
    }

    private fun normaliseMac(value: String?): String? {
        if (value.isNullOrBlank()) return null
        val hex = value.replace(Regex("[^0-9A-Fa-f]"), "").uppercase()
        if (hex.length != 12) return null
        return hex.chunked(2).joinToString(":")
    }

    private fun readSystemProperty(key: String): String? {
        return try {
            val clazz = Class.forName("android.os.SystemProperties")
            val get = clazz.getMethod("get", String::class.java)
            (get.invoke(null, key) as? String)?.takeIf { it.isNotBlank() }
        } catch (e: Exception) {
            null
        }
    }

    private fun canInstallPackages(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    private fun openInstallSettings(): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ),
                )
            } else {
                startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
            }
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun installApk(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.error("bad_args", "Missing APK path", null)
            return
        }
        val file = File(path)
        if (!file.exists()) {
            result.error("missing_apk", "APK file not found", null)
            return
        }
        try {
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file,
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error("install_failed", e.message, null)
        }
    }
}
