package com.example.cash_radar

import java.security.MessageDigest

/** The callback and a later scan must address the same server-side event. */
object NotificationIdentity {
    fun eventKey(installation: String, sourcePackage: String, notificationKey: String, postedAt: Long, event: NotificationParser.Event): String {
        val identity = listOf(installation, sourcePackage, notificationKey, postedAt.toString(), event.kind,
            event.amount, event.currency, event.merchant, event.cardLast4, event.occurredAtMillis.toString()).joinToString("\u0000")
        val completeIdentity = if (event.targetLast4 == null) identity else identity + "\u0000" + event.targetLast4
        return MessageDigest.getInstance("SHA-256").digest(completeIdentity.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 255) }
    }
}
