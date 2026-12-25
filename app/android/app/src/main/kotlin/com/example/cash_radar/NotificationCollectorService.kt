package com.example.cash_radar

import android.app.Notification
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.Constraints
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import org.json.JSONObject
import java.util.concurrent.Executors

class NotificationCollectorService : NotificationListenerService() {
    private val executor = Executors.newSingleThreadExecutor()

    override fun onListenerConnected() {
        super.onListenerConnected()
        connected = this
    }

    override fun onListenerDisconnected() {
        if (connected === this) connected = null
        super.onListenerDisconnected()
    }

    private fun parseNotification(sbn: StatusBarNotification, owner: String, installation: String): NotificationParser.Event? {
        // Reject unrelated sources before reading their notification content.
        if (sbn.packageName !in NotificationParser.allowedPackages ||
            !NotificationAccess.isGranted(this) || !NotificationStore.enabled(this) ||
            NotificationStore.owner(this) != owner || NotificationStore.installation(this) != installation) return null
        val extras = sbn.notification.extras ?: return null
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()
        if (!NotificationParser.acceptsTitle(sbn.packageName, title)) return null
        val body = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString()
        return NotificationParser.parse(sbn.packageName, title, body, sbn.postTime, NotificationStore.sbpRecipientMask(this, owner), NotificationStore.sbpPhoneHash(this, owner))
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (sbn.packageName !in NotificationParser.allowedPackages || !NotificationStore.enabled(this)) return
        val owner = NotificationStore.owner(this) ?: return
        val installation = NotificationStore.installation(this) ?: return
        val parsed = parseNotification(sbn, owner, installation) ?: return
        executor.execute { enqueue(applicationContext, sbn.packageName, sbn.key, sbn.postTime, parsed, owner, installation) }
    }

    private fun scan(owner: String, callback: (Map<String, Int>?, String?) -> Unit) {
        val installation = NotificationStore.installation(this)
        if (!NotificationAccess.isGranted(this) || !NotificationStore.enabled(this) ||
            NotificationStore.owner(this) != owner || installation == null) {
            callback(null, "not_enabled")
            return
        }
        try {
            executor.execute {
                try {
                    if (connected !== this || !NotificationAccess.isGranted(this) ||
                        !NotificationStore.enabled(this) || NotificationStore.owner(this) != owner ||
                        NotificationStore.installation(this) != installation) {
                        Handler(Looper.getMainLooper()).post { callback(null, "not_connected") }
                        return@execute
                    }
                    val notifications = activeNotifications ?: emptyArray()
                    var recognized = 0
                    var queued = 0
                    for (sbn in notifications) {
                        val parsed = parseNotification(sbn, owner, installation) ?: continue
                        recognized++
                        if (enqueue(applicationContext, sbn.packageName, sbn.key, sbn.postTime,
                                parsed, owner, installation, scheduleUpload = false) != null) queued++
                    }
                    if (NotificationStore.owner(this) != owner || NotificationStore.installation(this) != installation ||
                        !NotificationAccess.isGranted(this) || !NotificationStore.enabled(this)) {
                        Handler(Looper.getMainLooper()).post { callback(null, "not_enabled") }
                        return@execute
                    }
                    if (NotificationStore.count(this) > 0) schedule(this)
                    Handler(Looper.getMainLooper()).post { callback(mapOf("recognized" to recognized, "queued" to queued), null) }
                } catch (_: Exception) {
                    Handler(Looper.getMainLooper()).post { callback(null, "scan_failed") }
                }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            callback(null, "not_connected")
        }
    }

    override fun onDestroy() {
        if (connected === this) connected = null
        executor.shutdown()
        super.onDestroy()
    }

    companion object {
        @Volatile private var connected: NotificationCollectorService? = null

        fun scanActive(owner: String, callback: (Map<String, Int>?, String?) -> Unit) {
            val service = connected
            if (service == null) callback(null, "not_connected") else service.scan(owner, callback)
        }

        internal fun enqueue(ctx:Context,sourcePackage:String,notificationKey:String,postedAt:Long,parsed:NotificationParser.Event,owner:String,installation:String,scheduleUpload:Boolean = true):String? {
            if(sourcePackage !in NotificationParser.allowedPackages || !NotificationAccess.isGranted(ctx) || !NotificationStore.enabled(ctx))return null
            val eventKey = NotificationIdentity.eventKey(installation, sourcePackage, notificationKey, postedAt, parsed)
            val event=JSONObject().put("event_key",eventKey).put("source",parsed.source).put("kind",parsed.kind).put("amount",parsed.amount)
                .put("currency",parsed.currency).put("merchant",parsed.merchant).put("card_last4",parsed.cardLast4 ?: "")
                .put("occurred_at",NotificationParser.iso(parsed.occurredAtMillis)).put("time_source",parsed.timeSource)
            if (parsed.targetLast4 != null) event.put("target_last4",parsed.targetLast4)
            if (parsed.equivalentAmount != null) {
                event.put("equivalent_amount", parsed.equivalentAmount)
                    .put("equivalent_currency", parsed.equivalentCurrency)
            }
            if(!NotificationStore.append(ctx,event,owner,installation))return null
            if (scheduleUpload) schedule(ctx)
            return eventKey
        }
        fun schedule(ctx:Context) {
            val work=OneTimeWorkRequestBuilder<NotificationUploadWorker>().setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build()).build()
            WorkManager.getInstance(ctx).enqueueUniqueWork("cashradar-notification-upload",ExistingWorkPolicy.APPEND_OR_REPLACE,work)
        }
    }
}
