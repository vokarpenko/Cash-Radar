package com.example.cash_radar

import android.content.Context
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class NotificationUploadWorker(context: Context, parameters: WorkerParameters) :
    Worker(context, parameters) {
    override fun doWork(): Result {
        val context = applicationContext
        while (!isStopped && NotificationAccess.isGranted(context)) {
            val (config, event) = NotificationStore.first(context) ?: return Result.success()
            val deviceId = config.optString("device_id")
            val eventKey = event.optString("event_key")
            val publicKey = config.optString("public_key")
            val token = config.optString("device_token")
            if (publicKey.isEmpty() || !deviceTokenPattern.matches(token)) {
                NotificationStore.pause(context, deviceId)
                return Result.failure()
            }

            val outcome = try {
                // A rate outage must not discard the original or stall unrelated notifications.
                val quoted = try { NotificationRates.enrich(event) } catch (_: Exception) { false }
                if (quoted && !NotificationStore.saveQuote(context, deviceId, event)) return Result.retry()
                if (isStopped || !NotificationAccess.isGranted(context)) return Result.success()
                upload(config.getString("url"), publicKey, token, event)
            } catch (_: Exception) {
                UploadResult.RETRY
            }
            when (outcome) {
                UploadResult.ACCEPTED, UploadResult.INVALID_EVENT -> {
                    val removed = NotificationStore.remove(
                        context, deviceId, eventKey, rejected = outcome == UploadResult.INVALID_EVENT,
                    )
                    if (!removed) return Result.retry()
                }
                UploadResult.INVALID_DEVICE -> {
                    NotificationStore.pause(context, deviceId)
                    return Result.failure()
                }
                UploadResult.RETRY -> return Result.retry()
            }
        }
        return Result.success()
    }

    private fun upload(baseUrl: String, publicKey: String, token: String, event: JSONObject): UploadResult {
        val endpoint = URL("$baseUrl/rest/v1/rpc/ingest_notification_event")
        val connection = endpoint.openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.requestMethod = "POST"
            connection.connectTimeout = 15_000
            connection.readTimeout = 15_000
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("apikey", publicKey)
            if (publicKey.startsWith("eyJ")) {
                connection.setRequestProperty("Authorization", "Bearer $publicKey")
            }
            val body = JSONObject().put("p_device_token", token).put("p_event", event)
            connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            return when (connection.responseCode) {
                in 200..299 -> {
                    val response = connection.inputStream.bufferedReader().use { JSONObject(it.readText()) }
                    if (response.optString("id").isNotEmpty()) UploadResult.ACCEPTED else UploadResult.RETRY
                }
                401, 403 -> UploadResult.INVALID_DEVICE
                400 -> {
                    val response = connection.errorStream?.bufferedReader()?.use { JSONObject(it.readText()) }
                    if (response?.optString("code") == "22023") UploadResult.INVALID_EVENT else UploadResult.RETRY
                }
                else -> UploadResult.RETRY
            }
        } finally {
            connection.disconnect()
        }
    }

    private enum class UploadResult { ACCEPTED, INVALID_EVENT, INVALID_DEVICE, RETRY }

    private companion object {
        val deviceTokenPattern = Regex("^[0-9a-f]{64}$")
    }
}
