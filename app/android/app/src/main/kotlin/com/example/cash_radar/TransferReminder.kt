package com.example.cash_radar

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import java.util.concurrent.TimeUnit

/** Local reminders contain no account numbers, amounts or session credentials. */
class TransferReminder(context: Context, params: WorkerParameters) : Worker(context, params) {
    companion object {
        const val ACTION = "cashradar.CHECK_TRANSFER"
        private const val CHANNEL = "transfers"
        private const val TAG = "cashradar-transfer-"
        private const val PREFS = "transfer_reminders"

        fun syncOwner(context: Context, owner: String?) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (prefs.getString("owner", null) == owner) return
            prefs.edit().putString("owner", owner).apply()
            WorkManager.getInstance(context).cancelAllWorkByTag(TAG)
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.activeNotifications.filter { it.tag?.startsWith(TAG) == true }
                .forEach { manager.cancel(it.tag, it.id) }
        }

        fun cancel(context: Context, id: String) {
            WorkManager.getInstance(context).cancelUniqueWork(TAG + id)
            context.getSystemService(NotificationManager::class.java).cancel(TAG + id, 1)
        }

        fun schedule(context: Context, owner: String, id: String, bank: String, delay: Long): Boolean {
            if (owner != context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("owner", null)) return false
            require(bank == "acba_am" || bank == "ameria_am")
            val manager = context.getSystemService(NotificationManager::class.java)
            if (Build.VERSION.SDK_INT >= 26) {
                manager.createNotificationChannel(NotificationChannel(
                    CHANNEL, "Переводы в пути", NotificationManager.IMPORTANCE_DEFAULT
                ))
                if (manager.getNotificationChannel(CHANNEL).importance == NotificationManager.IMPORTANCE_NONE) return false
            }
            if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
            val request = OneTimeWorkRequestBuilder<TransferReminder>()
                .setInputData(workDataOf("owner" to owner, "id" to id, "bank" to bank))
                .setInitialDelay(delay.coerceAtLeast(0L), TimeUnit.MILLISECONDS)
                .addTag(TAG).build()
            manager.cancel(TAG + id, 1)
            WorkManager.getInstance(context).enqueueUniqueWork(TAG + id, ExistingWorkPolicy.REPLACE, request)
            return true
        }
    }

    override fun doWork(): Result {
        val ctx = applicationContext
        val id = inputData.getString("id") ?: return Result.failure()
        val owner = inputData.getString("owner") ?: return Result.failure()
        if (ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("owner", null) != owner) return Result.success()
        val bank = if (inputData.getString("bank") == "acba_am") "ACBA" else "Ameria"
        val intent = Intent(ctx, MainActivity::class.java).setAction(ACTION)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(ctx, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_transfer)
            .setContentTitle("Деньги уже пришли в $bank?")
            .setContentText("Проверьте зачисление и подтвердите сумму в Cash Radar.")
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(open).setAutoCancel(true).build()
        if (!isStopped) {
            try {
                ctx.getSystemService(NotificationManager::class.java).notify(TAG + id, 1, notification)
            } catch (_: SecurityException) {
                // Permission was revoked after scheduling. The dashboard remains available.
            }
        }
        return Result.success()
    }
}
