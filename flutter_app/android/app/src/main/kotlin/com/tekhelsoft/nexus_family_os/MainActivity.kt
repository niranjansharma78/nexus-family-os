package com.tekhelsoft.nexus_family_os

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
