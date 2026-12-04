package com.example.cash_radar

import org.junit.Assert.*
import org.junit.Test

class NotificationIdentityTest {
    @Test fun callbackAndLaterScanHaveTheSameKeyButDifferentNotificationsDoNot() {
        val time = 1_800_000_000_000L
        val event = requireNotNull(NotificationParser.parse(
            NotificationParser.WALLET, "Synthetic Shop",
            "AMD 1,550.00 with Ameriabank Mastercard Standard ••1111", time,
        ))
        fun key(notification: String, installation: String = "install") =
            NotificationIdentity.eventKey(installation, NotificationParser.WALLET, notification, time, event)
        assertEquals(key("same"), key("same"))
        assertNotEquals(key("same"), key("other"))
        assertNotEquals(key("same"), key("same", "other-install"))
        assertEquals(64, key("same").length)
    }
}
