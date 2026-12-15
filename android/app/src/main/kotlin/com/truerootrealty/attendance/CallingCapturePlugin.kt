package com.truerootrealty.attendance

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.CallLog
import android.telephony.PhoneStateListener
import android.telephony.SubscriptionManager
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.TimeZone

/**
 * Native Android bridge for reading call logs, SIM slot metadata, live call
 * state transitions, and device call-recording capabilities.
 */
class CallingCapturePlugin(
    private val context: Context,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "com.truerootrealty.attendance/calling_capture"
        const val EVENT_CHANNEL = "com.truerootrealty.attendance/calling_events"
    }

    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null

    private val mainHandler = Handler(Looper.getMainLooper())
    private var callLogObserver: ContentObserver? = null
    private var telephonyCallback: Any? = null
    @Suppress("DEPRECATION")
    private var legacyPhoneStateListener: PhoneStateListener? = null
    private var isMonitoring = false
    private var lastCallState: Int = TelephonyManager.CALL_STATE_IDLE
    private var activeCallStartedAtMs: Long? = null

    fun attach(messenger: BinaryMessenger) {
        methodChannel = MethodChannel(messenger, METHOD_CHANNEL).apply {
            setMethodCallHandler(this@CallingCapturePlugin)
        }
        eventChannel = EventChannel(messenger, EVENT_CHANNEL).apply {
            setStreamHandler(this@CallingCapturePlugin)
        }
    }

    fun detach() {
        stopMonitoring()
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        eventChannel?.setStreamHandler(null)
        eventChannel = null
        eventSink = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "fetchCallLogsSince" -> {
                val sinceEpochMs = (call.argument<Number>("sinceEpochMs")?.toLong()) ?: 0L
                val limit = (call.argument<Number>("limit")?.toInt()) ?: 200
                try {
                    val records = fetchCallLogsSince(sinceEpochMs, limit)
                    result.success(records)
                } catch (sec: SecurityException) {
                    result.error(
                        "PERMISSION_DENIED",
                        "READ_CALL_LOG permission is required to read Android call logs.",
                        sec.message,
                    )
                } catch (e: Exception) {
                    result.error("CALL_LOG_ERROR", e.message, null)
                }
            }
            "startMonitoring" -> {
                try {
                    startMonitoring()
                    result.success(true)
                } catch (sec: SecurityException) {
                    result.error(
                        "PERMISSION_DENIED",
                        "Phone and call-log permissions are required to monitor calls.",
                        sec.message,
                    )
                } catch (e: Exception) {
                    result.error("MONITOR_ERROR", e.message, null)
                }
            }
            "stopMonitoring" -> {
                stopMonitoring()
                result.success(true)
            }
            "getDeviceCallCapabilities" -> {
                result.success(getDeviceCallCapabilities())
            }
            else -> result.notImplemented()
        }
    }

    private fun hasPermission(permission: String): Boolean {
        return ContextCompat.checkSelfPermission(context, permission) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun getDeviceCallCapabilities(): Map<String, Any?> {
        val hasPhoneState = hasPermission(Manifest.permission.READ_PHONE_STATE)
        val hasCallLog = hasPermission(Manifest.permission.READ_CALL_LOG)
        val simCount = if (hasPhoneState) {
            try {
                val subMgr = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE)
                    as? SubscriptionManager
                @SuppressLint("MissingPermission")
                val list = subMgr?.activeSubscriptionInfoList
                list?.size ?: 0
            } catch (_: Exception) {
                0
            }
        } else {
            null
        }
        return mapOf(
            "hasReadPhoneState" to hasPhoneState,
            "hasReadCallLog" to hasCallLog,
            // Unprivileged Android apps cannot capture two-way voice audio unless
            // a managed/OEM call recorder integration is explicitly present.
            "recordingSupported" to false,
            "activeSimCount" to simCount,
        )
    }

    @SuppressLint("MissingPermission")
    private fun fetchCallLogsSince(sinceEpochMs: Long, limit: Int): List<Map<String, Any?>> {
        if (!hasPermission(Manifest.permission.READ_CALL_LOG)) {
            throw SecurityException("Missing READ_CALL_LOG permission")
        }

        val projection = arrayOf(
            CallLog.Calls._ID,
            CallLog.Calls.NUMBER,
            CallLog.Calls.NUMBER_PRESENTATION,
            CallLog.Calls.TYPE,
            CallLog.Calls.DATE,
            CallLog.Calls.DURATION,
            CallLog.Calls.PHONE_ACCOUNT_ID,
        )

        val selection = "${CallLog.Calls.DATE} > ?"
        val selectionArgs = arrayOf(sinceEpochMs.toString())
        val sortOrder = "${CallLog.Calls.DATE} ASC"

        val results = mutableListOf<Map<String, Any?>>()
        val slotLookup = buildSimSlotLookup()

        context.contentResolver.query(
            CallLog.Calls.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            sortOrder,
        )?.use { cursor ->
            val idIdx = cursor.getColumnIndex(CallLog.Calls._ID)
            val numberIdx = cursor.getColumnIndex(CallLog.Calls.NUMBER)
            val presentationIdx = cursor.getColumnIndex(CallLog.Calls.NUMBER_PRESENTATION)
            val typeIdx = cursor.getColumnIndex(CallLog.Calls.TYPE)
            val dateIdx = cursor.getColumnIndex(CallLog.Calls.DATE)
            val durationIdx = cursor.getColumnIndex(CallLog.Calls.DURATION)
            val accountIdx = cursor.getColumnIndex(CallLog.Calls.PHONE_ACCOUNT_ID)

            while (cursor.moveToNext() && results.size < limit) {
                val nativeId = if (idIdx >= 0) cursor.getString(idIdx) else null
                val rawNumber = if (numberIdx >= 0) cursor.getString(numberIdx) else null
                val presentation = if (presentationIdx >= 0 && !cursor.isNull(presentationIdx)) {
                    cursor.getInt(presentationIdx)
                } else {
                    CallLog.Calls.PRESENTATION_ALLOWED
                }
                val callType = if (typeIdx >= 0) cursor.getInt(typeIdx) else CallLog.Calls.INCOMING_TYPE
                val startedAtMs = if (dateIdx >= 0) cursor.getLong(dateIdx) else 0L
                val durationSec: Int? = if (durationIdx >= 0 && !cursor.isNull(durationIdx)) {
                    cursor.getInt(durationIdx).coerceAtLeast(0)
                } else {
                    null
                }
                val accountId = if (accountIdx >= 0) cursor.getString(accountIdx) else null

                val direction = when (callType) {
                    CallLog.Calls.OUTGOING_TYPE -> "OUTGOING"
                    else -> "INCOMING"
                }

                val connectionState = when (callType) {
                    CallLog.Calls.MISSED_TYPE -> "MISSED"
                    CallLog.Calls.REJECTED_TYPE -> "REJECTED"
                    CallLog.Calls.BLOCKED_TYPE -> "BLOCKED"
                    CallLog.Calls.VOICEMAIL_TYPE -> "VOICEMAIL"
                    CallLog.Calls.OUTGOING_TYPE ->
                        if ((durationSec ?: 0) > 0) "CONNECTED" else "UNANSWERED"
                    CallLog.Calls.INCOMING_TYPE ->
                        if ((durationSec ?: 0) > 0) "CONNECTED" else "UNANSWERED"
                    else -> "UNKNOWN"
                }

                val normalizedPhone = normalizePhoneNumber(rawNumber, presentation)
                val simSlot = resolveSimSlot(accountId, slotLookup)
                val tzOffsetMinutes = TimeZone.getDefault().getOffset(startedAtMs) / 60000

                results.add(
                    mapOf(
                        "nativeCallId" to (nativeId ?: "${startedAtMs}_$direction"),
                        "phoneNumber" to normalizedPhone,
                        "direction" to direction,
                        "simSlot" to simSlot,
                        "connectionState" to connectionState,
                        "startedAtEpochMs" to startedAtMs,
                        "durationSeconds" to durationSec,
                        "timeZoneOffsetMinutes" to tzOffsetMinutes,
                        "recordingSupported" to false,
                    ),
                )
            }
        }

        return results
    }

    private fun normalizePhoneNumber(raw: String?, presentation: Int): String? {
        val withheldPresentation = presentation == CallLog.Calls.PRESENTATION_RESTRICTED ||
            presentation == CallLog.Calls.PRESENTATION_UNKNOWN ||
            presentation == CallLog.Calls.PRESENTATION_PAYPHONE ||
            (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                presentation == CallLog.Calls.PRESENTATION_UNAVAILABLE)
        if (withheldPresentation) {
            return null
        }
        val trimmed = raw?.trim() ?: return null
        if (trimmed.isEmpty()) return null
        val lower = trimmed.lowercase()
        if (trimmed == "-1" ||
            trimmed == "-2" ||
            trimmed == "-3" ||
            lower == "unknown" ||
            lower == "private" ||
            lower == "private number" ||
            lower == "withheld" ||
            lower == "anonymous"
        ) {
            return null
        }
        return trimmed
    }

    @SuppressLint("MissingPermission")
    private fun buildSimSlotLookup(): Map<String, Int> {
        if (!hasPermission(Manifest.permission.READ_PHONE_STATE)) {
            return emptyMap()
        }
        return try {
            val subMgr = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE)
                as? SubscriptionManager ?: return emptyMap()
            val list = subMgr.activeSubscriptionInfoList ?: return emptyMap()
            val map = mutableMapOf<String, Int>()
            for (info in list) {
                map[info.subscriptionId.toString()] = info.simSlotIndex
                val iccId = info.iccId?.trim()
                if (!iccId.isNullOrEmpty()) {
                    map[iccId] = info.simSlotIndex
                }
            }
            map
        } catch (_: Exception) {
            emptyMap()
        }
    }

    private fun resolveSimSlot(accountId: String?, slotLookup: Map<String, Int>): Int? {
        val trimmed = accountId?.trim() ?: return null
        if (trimmed.isEmpty()) return null
        slotLookup[trimmed]?.let { return it }

        for ((key, slot) in slotLookup) {
            if (trimmed.contains(key, ignoreCase = true)) {
                return slot
            }
        }

        val numeric = trimmed.toIntOrNull()
        if (numeric != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val slot = SubscriptionManager.getSlotIndex(numeric)
            if (slot >= 0) return slot
        }
        return null
    }

    @SuppressLint("MissingPermission")
    private fun startMonitoring() {
        if (isMonitoring) return
        if (!hasPermission(Manifest.permission.READ_CALL_LOG) ||
            !hasPermission(Manifest.permission.READ_PHONE_STATE)
        ) {
            throw SecurityException("Missing READ_CALL_LOG or READ_PHONE_STATE permission")
        }

        val observer = object : ContentObserver(mainHandler) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                super.onChange(selfChange, uri)
                emitEvent(
                    mapOf(
                        "type" to "CALL_LOG_CHANGED",
                        "timestampEpochMs" to System.currentTimeMillis(),
                    ),
                )
            }
        }
        context.contentResolver.registerContentObserver(
            CallLog.Calls.CONTENT_URI,
            true,
            observer,
        )
        callLogObserver = observer

        val telephony = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
        if (telephony != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val callback = object : TelephonyCallback(), TelephonyCallback.CallStateListener {
                    override fun onCallStateChanged(state: Int) {
                        handleTelephonyStateChange(state)
                    }
                }
                telephony.registerTelephonyCallback(context.mainExecutor, callback)
                telephonyCallback = callback
            } else {
                @Suppress("DEPRECATION")
                val listener = object : PhoneStateListener() {
                    @Deprecated("Deprecated in Java")
                    override fun onCallStateChanged(state: Int, phoneNumber: String?) {
                        handleTelephonyStateChange(state)
                    }
                }
                @Suppress("DEPRECATION")
                telephony.listen(listener, PhoneStateListener.LISTEN_CALL_STATE)
                legacyPhoneStateListener = listener
            }
        }

        isMonitoring = true
    }

    private fun handleTelephonyStateChange(state: Int) {
        val nowMs = System.currentTimeMillis()
        val stateName = when (state) {
            TelephonyManager.CALL_STATE_RINGING -> "RINGING"
            TelephonyManager.CALL_STATE_OFFHOOK -> {
                if (activeCallStartedAtMs == null) {
                    activeCallStartedAtMs = nowMs
                }
                "OFFHOOK"
            }
            TelephonyManager.CALL_STATE_IDLE -> "IDLE"
            else -> "UNKNOWN"
        }

        val endedFromActive = lastCallState != TelephonyManager.CALL_STATE_IDLE &&
            state == TelephonyManager.CALL_STATE_IDLE
        val connectedDurationSeconds: Int? = if (endedFromActive && activeCallStartedAtMs != null) {
            ((nowMs - activeCallStartedAtMs!!) / 1000L).toInt().coerceAtLeast(0)
        } else {
            null
        }
        if (state == TelephonyManager.CALL_STATE_IDLE) {
            activeCallStartedAtMs = null
        }
        lastCallState = state

        emitEvent(
            mapOf(
                "type" to "CALL_STATE_CHANGED",
                "connectionState" to stateName,
                "timestampEpochMs" to nowMs,
                "measuredConnectedDurationSeconds" to connectedDurationSeconds,
            ),
        )
    }

    private fun stopMonitoring() {
        if (!isMonitoring) return
        callLogObserver?.let {
            try {
                context.contentResolver.unregisterContentObserver(it)
            } catch (_: Exception) {}
        }
        callLogObserver = null

        val telephony = context.getSystemService(Context.TELEPHONY_SERVICE) as? TelephonyManager
        if (telephony != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (telephonyCallback as? TelephonyCallback)?.let {
                    try {
                        telephony.unregisterTelephonyCallback(it)
                    } catch (_: Exception) {}
                }
                telephonyCallback = null
            } else {
                @Suppress("DEPRECATION")
                legacyPhoneStateListener?.let {
                    try {
                        telephony.listen(it, PhoneStateListener.LISTEN_NONE)
                    } catch (_: Exception) {}
                }
                legacyPhoneStateListener = null
            }
        }

        isMonitoring = false
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }
}
