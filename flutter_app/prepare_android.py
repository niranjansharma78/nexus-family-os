from pathlib import Path
import subprocess
import shutil
import sys

root=Path(__file__).resolve().parent
android=root/"android"

def flutter_command():
    # On Windows Flutter is normally flutter.bat. Python's CreateProcess does not
    # reliably execute .bat files directly, so resolve it explicitly and use cmd /c.
    found=shutil.which("flutter") or shutil.which("flutter.bat")
    if not found:
        raise SystemExit(
            "Flutter could not be found in PATH.\n"
            "Open the same terminal where `flutter --version` works and run this script again."
        )
    if sys.platform.startswith("win"):
        return ["cmd","/c",found]
    return [found]

FLUTTER=flutter_command()

def run_flutter(*args):
    cmd=FLUTTER+list(args)
    print(">", " ".join(cmd))
    subprocess.check_call(cmd,cwd=root)

if not android.exists():
    print("Creating Android/Web platform folders...")
    run_flutter(
        "create",".",
        "--platforms=android,web",
        "--org","com.tekhelsoft",
        "--project-name","nexus_family_os"
    )
else:
    print("Android platform folder already exists — keeping it.")

manifest=root/"android/app/src/main/AndroidManifest.xml"
if manifest.exists():
    t=manifest.read_text(encoding="utf-8")
    if 'android.permission.READ_SMS' not in t:
        t=t.replace(
            "<application",
            '<uses-permission android:name="android.permission.READ_SMS"/>\n    <application',
            1
        )
    if 'android:usesCleartextTraffic=' not in t:
        t=t.replace("<application",'<application android:usesCleartextTraffic="true"',1)
    t=t.replace('android:label="nexus_family_os"','android:label="Nexus Family OS"')
    manifest.write_text(t,encoding="utf-8")


# Install Nexus' own Android document picker / PDF saver.
# This deliberately avoids file_picker/android_file_picker and file_saver plugins.
main_activity=root/"android/app/src/main/kotlin/com/tekhelsoft/nexus_family_os/MainActivity.kt"
main_activity.parent.mkdir(parents=True,exist_ok=True)
main_activity.write_text(r"""package com.tekhelsoft.nexus_family_os

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity: FlutterActivity() {
    private val channelName = "nexus.family/files"
    private val pickRequest = 4101
    private val saveRequest = 4102
    private val smsPermissionRequest = 5101
    private var pendingResult: MethodChannel.Result? = null
    private var pendingSaveBytes: ByteArray? = null
    private var pendingSmsDays: Int = 14

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            channelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "pickStatement" -> {
                    if (pendingResult != null) {
                        result.error("BUSY", "A file request is already open", null)
                        return@setMethodCallHandler
                    }
                    pendingResult = result
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        putExtra(
                            Intent.EXTRA_MIME_TYPES,
                            arrayOf(
                                "text/csv",
                                "text/plain",
                                "application/pdf",
                                "application/vnd.ms-excel",
                                "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
                            )
                        )
                    }
                    startActivityForResult(intent, pickRequest)
                }

                "savePdf" -> {
                    if (pendingResult != null) {
                        result.error("BUSY", "A file request is already open", null)
                        return@setMethodCallHandler
                    }
                    val name = call.argument<String>("name") ?: "nexus-report.pdf"
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null) {
                        result.error("NO_DATA", "No PDF data received", null)
                        return@setMethodCallHandler
                    }
                    pendingResult = result
                    pendingSaveBytes = bytes
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/pdf"
                        putExtra(Intent.EXTRA_TITLE, name)
                    }
                    startActivityForResult(intent, saveRequest)
                }

                "scanFinancialSms" -> {
                    if (pendingResult != null) {
                        result.error("BUSY", "Another Nexus system request is open", null)
                        return@setMethodCallHandler
                    }
                    pendingSmsDays = (call.argument<Int>("days") ?: 14).coerceIn(1, 90)
                    if (ContextCompat.checkSelfPermission(
                            this, Manifest.permission.READ_SMS
                        ) != PackageManager.PERMISSION_GRANTED) {
                        pendingResult = result
                        requestPermissions(
                            arrayOf(Manifest.permission.READ_SMS),
                            smsPermissionRequest
                        )
                    } else {
                        try {
                            result.success(scanFinancialSms(pendingSmsDays))
                        } catch (e: Exception) {
                            result.error("SMS_SCAN_FAILED", e.message, null)
                        }
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun scanFinancialSms(days: Int): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        val uri = Uri.parse("content://sms/inbox")
        val since = System.currentTimeMillis() - days.toLong() * 24L * 60L * 60L * 1000L
        val cursor = contentResolver.query(
            uri,
            arrayOf("_id", "address", "body", "date"),
            "date>=?",
            arrayOf(since.toString()),
            "date DESC"
        ) ?: return out

        val amountRegex = Regex("(?i)(?:INR|Rs\\.?|₹)\\s*([\\d,]+(?:\\.\\d{1,2})?)")
        val entityRegex = Regex("(?i)(?:\\bat\\b|\\bto\\b|\\bfrom\\b|\\bby\\b)\\s+([A-Za-z0-9 ._@&/\\-]{2,50})")
        val accountRegex = Regex("(?i)(?:a/c|acct|account|card|xx|x)[^0-9]{0,12}([0-9]{4})")
        val refRegex = Regex("(?i)(?:ref|txn|utr|upi)[^A-Za-z0-9]{0,5}([A-Za-z0-9\\-]{6,40})")
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US)

        cursor.use { c ->
            val addressIndex = c.getColumnIndex("address")
            val bodyIndex = c.getColumnIndex("body")
            val dateIndex = c.getColumnIndex("date")
            while (c.moveToNext() && out.size < 500) {
                val sender = if (addressIndex >= 0) c.getString(addressIndex) ?: "" else ""
                val body = if (bodyIndex >= 0) c.getString(bodyIndex) ?: "" else ""
                val lower = body.lowercase(Locale.US)
                val amountMatch = amountRegex.find(body) ?: continue
                val amount = amountMatch.groupValues[1].replace(",", "").toDoubleOrNull() ?: continue

                val ownerDebit = listOf(
                    "debited from", "debited from your", "spent on", "withdrawn from",
                    "paid from", "debit of", "has been debited"
                ).any { lower.contains(it) }
                val ownerCredit = listOf(
                    "credited to your", "credited to a/c", "credited to account",
                    "received in", "deposited in", "has been credited", "credit of"
                ).any { lower.contains(it) }
                val genericDebit = listOf("debited", "spent", "purchase", "withdrawn", "paid")
                    .any { lower.contains(it) }
                val genericCredit = listOf("credited", "received", "deposited", "refund", "reversal")
                    .any { lower.contains(it) }

                val direction = when {
                    ownerDebit && !ownerCredit -> "debit"
                    ownerCredit && !ownerDebit -> "credit"
                    ownerDebit && ownerCredit -> {
                        val debitPos = lower.indexOf("debited")
                        val creditPos = lower.indexOf("credited")
                        if (debitPos >= 0 && (creditPos < 0 || debitPos < creditPos)) "debit" else "credit"
                    }
                    genericDebit && !genericCredit -> "debit"
                    genericCredit && !genericDebit -> "credit"
                    genericDebit && genericCredit -> {
                        val debitPos = listOf("debited","spent","withdrawn","paid")
                            .map { lower.indexOf(it) }.filter { it >= 0 }.minOrNull() ?: Int.MAX_VALUE
                        val creditPos = listOf("credited","received","deposited","refund","reversal")
                            .map { lower.indexOf(it) }.filter { it >= 0 }.minOrNull() ?: Int.MAX_VALUE
                        if (debitPos < creditPos) "debit" else "credit"
                    }
                    else -> continue
                }

                val merchant = entityRegex.find(body)?.groupValues?.getOrNull(1)
                    ?.trim()?.take(100)
                    ?: sender.take(80)
                val account = accountRegex.find(body)?.groupValues?.getOrNull(1) ?: ""
                val reference = refRegex.find(body)?.groupValues?.getOrNull(1)?.take(80) ?: ""
                val millis = if (dateIndex >= 0) c.getLong(dateIndex) else System.currentTimeMillis()

                out.add(mapOf(
                    "sms_date" to format.format(Date(millis)),
                    "sender" to sender.take(80),
                    "direction" to direction,
                    "amount" to amount,
                    "merchant_hint" to merchant,
                    "account_hint" to account,
                    "reference_hint" to reference
                ))
            }
        }
        return out
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == smsPermissionRequest) {
            val result = pendingResult
            pendingResult = null
            if (result == null) return
            if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                try {
                    result.success(scanFinancialSms(pendingSmsDays))
                } catch (e: Exception) {
                    result.error("SMS_SCAN_FAILED", e.message, null)
                }
            } else {
                result.error("SMS_PERMISSION_DENIED", "SMS access was not granted", null)
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == pickRequest) {
            val result = pendingResult
            pendingResult = null
            if (result == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return
            }

            try {
                val uri = data.data!!
                val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                    ?: throw Exception("Could not read selected file")
                val name = displayName(uri) ?: "statement"
                result.success(mapOf("name" to name, "bytes" to bytes))
            } catch (e: Exception) {
                result.error("READ_FAILED", e.message, null)
            }
            return
        }

        if (requestCode == saveRequest) {
            val result = pendingResult
            val bytes = pendingSaveBytes
            pendingResult = null
            pendingSaveBytes = null
            if (result == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return
            }

            try {
                val uri = data.data!!
                contentResolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes ?: ByteArray(0))
                    out.flush()
                } ?: throw Exception("Could not open destination")
                result.success(true)
            } catch (e: Exception) {
                result.error("SAVE_FAILED", e.message, null)
            }
        }
    }

    private fun displayName(uri: Uri): String? {
        var cursor: Cursor? = null
        return try {
            cursor = contentResolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
            )
            if (cursor != null && cursor.moveToFirst()) {
                val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (index >= 0) cursor.getString(index) else null
            } else null
        } finally {
            cursor?.close()
        }
    }
}
""",encoding="utf-8")
print("Installed Nexus native Android file bridge:",main_activity)


# Nexus branded native Android launch screen.
res=root/"android/app/src/main/res"
(res/"drawable").mkdir(parents=True,exist_ok=True)
(res/"drawable-v21").mkdir(parents=True,exist_ok=True)
(res/"values").mkdir(parents=True,exist_ok=True)
(res/"values-night").mkdir(parents=True,exist_ok=True)

nexus_mark="""<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="96dp" android:height="96dp"
    android:viewportWidth="96" android:viewportHeight="96">
    <path android:fillColor="#FFFFFF"
        android:pathData="M24,72 L24,24 L35,24 L62,59 L62,24 L73,24 L73,72 L62,72 L35,38 L35,72 Z"/>
    <path android:fillColor="#65E3E4"
        android:pathData="M60,19 L71,10 L82,19 L82,31 L75,31 L75,23 L67,23 L67,31 L60,31 Z"/>
    <path android:fillColor="#FFFFFF"
        android:pathData="M38,79 A3.3,3.3 0,1 0,38,85.6 A3.3,3.3 0,1 0,38,79"/>
    <path android:fillColor="#D8E8FF"
        android:pathData="M48,79.5 A3,3 0,1 0,48,85.5 A3,3 0,1 0,48,79.5"/>
    <path android:fillColor="#B7CBFF"
        android:pathData="M57,80 A2.6,2.6 0,1 0,57,85.2 A2.6,2.6 0,1 0,57,80"/>
</vector>
"""

(res/"drawable/nexus_splash_mark.xml").write_text(nexus_mark,encoding="utf-8")

# Adaptive launcher icon for modern Android.
(res/"mipmap-anydpi-v26").mkdir(parents=True,exist_ok=True)
(res/"drawable/nexus_launcher_foreground.xml").write_text(nexus_mark,encoding="utf-8")
(res/"drawable/nexus_launcher_foreground_safe.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item android:drawable="@drawable/nexus_launcher_foreground"
          android:left="20dp" android:top="20dp"
          android:right="20dp" android:bottom="20dp" />
</layer-list>
""",encoding="utf-8")
colors_path=res/"values/colors.xml"
colors_path.write_text("""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="nexus_launcher_bg">#155DE9</color>
</resources>
""",encoding="utf-8")
adaptive="""<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/nexus_launcher_bg"/>
    <foreground android:drawable="@drawable/nexus_launcher_foreground_safe"/>
</adaptive-icon>
"""
(res/"mipmap-anydpi-v26/ic_launcher.xml").write_text(adaptive,encoding="utf-8")
(res/"mipmap-anydpi-v26/ic_launcher_round.xml").write_text(adaptive,encoding="utf-8")


launch="""<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item>
        <shape android:shape="rectangle">
            <solid android:color="#0C55C9"/>
        </shape>
    </item>
    <item android:width="112dp" android:height="112dp" android:gravity="center"
        android:drawable="@drawable/nexus_splash_mark"/>
</layer-list>
"""
(res/"drawable/launch_background.xml").write_text(launch,encoding="utf-8")
(res/"drawable-v21/launch_background.xml").write_text(launch,encoding="utf-8")

styles=res/"values/styles.xml"
if styles.exists():
    st=styles.read_text(encoding="utf-8")
    st=st.replace("@drawable/launch_background","@drawable/launch_background")
    styles.write_text(st,encoding="utf-8")

# Android 12+ native splash attributes are added where the generated theme supports them.
v31=res/"values-v31"
v31.mkdir(parents=True,exist_ok=True)
(v31/"styles.xml").write_text("""<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="LaunchTheme" parent="@android:style/Theme.Light.NoTitleBar">
        <item name="android:windowSplashScreenBackground">#0C55C9</item>
        <item name="android:windowSplashScreenAnimatedIcon">@drawable/nexus_splash_mark</item>
        <item name="android:windowSplashScreenIconBackgroundColor">#0C55C9</item>
        <item name="android:windowLightStatusBar">false</item>
        <item name="android:navigationBarColor">#0C55C9</item>
    </style>
    <style name="NormalTheme" parent="@android:style/Theme.Light.NoTitleBar">
        <item name="android:windowLightStatusBar">false</item>
        <item name="android:windowBackground">?android:colorBackground</item>
    </style>
</resources>
""",encoding="utf-8")
print("Installed Nexus native Android splash.")

print("Running flutter pub get...")
run_flutter("pub","get")

print()
print("Android project prepared successfully.")
print("For a physical phone, build/run with:")
print('flutter run -d <device-id> --dart-define=API_BASE_URL=http://YOUR_PC_LAN_IP:8000')
