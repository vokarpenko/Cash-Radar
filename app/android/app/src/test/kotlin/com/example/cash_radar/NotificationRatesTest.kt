package com.example.cash_radar

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class NotificationRatesTest {
    private val time = 1800000000000L
    private val page: String get() {
        val records = """
            a:{"acba-bank":"${'$'}b","ameriabank":"${'$'}c"}
            b:{"lastUpdated":1700000000000,"rates":{"USD":{"CARD":"${'$'}d","CLEARING":{"sell":"361"}}}}
            c:{"lastUpdated":1700000000000,"rates":"${'$'}e"}
            d:{"buy":"351","sell":"359.50"}
            e:{"CNY":{"CLEARING":{"buy":"50","sell":"55.50"}},"USD":{"CLEARING":{"sell":"360","buy":"355"}}}
        """.trimIndent()
        return "<script>self.__next_f.push(" + JSONArray().put(1).put(records) + ")</script>"
    }

    @Test fun bankAmountWinsAndOnlyLastFourAreKept() {
        val body = "PURCHASE\n478.95 CNY (26\u00a0200.36 AMD)\n4355********1234\nTEST*WholesaleShop, CHN\n2026-12-25 01:38:46"
        fun parse(text: String) = NotificationParser.parse(NotificationParser.ACBA, "ACBA BANK", text, time)
        val event = parse(body)!!
        assertEquals("478.95", event.amount)
        assertEquals("CNY", event.currency)
        assertEquals("26200.36", event.equivalentAmount)
        assertEquals("AMD", event.equivalentCurrency)
        assertEquals("1234", event.cardLast4)
        assertEquals("TEST*WholesaleShop, CHN", event.merchant)
        val usd = parse(body.replace("CNY (26\u00a0200.36 AMD)", "USD"))!!
        assertEquals("USD", usd.currency)
        assertNull(usd.equivalentAmount)
        assertNull(parse(body.replace("200.36","20.36")))
        assertNull(parse(body.replace("AMD","OTP")))
        val json = purchase("acba", "CNY").put("equivalent_amount",event.equivalentAmount)
        assertFalse(NotificationRates.enrich(json) { error("no request expected") })
    }

    @Test fun ameriaWithAndWithoutEquivalent() {
        val body = "PURCHASE | 478.95 CNY (26,200.36 AMD) | 5501***1111, | SHOP, CHN | 17.11.2026 20:54 | BALANCE: 4,500 AMD"
        fun parse(text: String) = NotificationParser.parse(NotificationParser.AMERIA,"ARKA transactions",text,time)!!
        assertEquals("26200.36",parse(body).equivalentAmount)
        assertNull(parse(body.replace(" (26,200.36 AMD)","")).equivalentAmount)
    }

    private fun purchase(bank: String, code: String) = JSONObject().put("source",bank)
        .put("kind","purchase").put("amount","478.95").put("currency",code)

    @Test fun bankSpecificQuotesAreRoundedOnlyOnceAndKeptOnRetry() {
        val cny = purchase("acba","CNY")
        assertTrue(NotificationRates.enrich(cny) { page })
        assertEquals("ameria", cny.getString("rate_bank"))
        assertEquals("26581.73", cny.getString("equivalent_amount"))
        assertFalse(NotificationRates.enrich(cny) { error("quote already frozen") })
        val usd = purchase("acba","USD")
        assertTrue(NotificationRates.enrich(usd) { page })
        assertEquals("359.50",usd.getString("rate_value"))
        val ameria = purchase("ameria","USD")
        assertTrue(NotificationRates.enrich(ameria) { page })
        assertEquals("360",ameria.getString("rate_value"))
        assertFalse(NotificationRates.enrich(purchase("ameria","CNY")) { "<html/>" })
        assertFalse(NotificationRates.enrich(purchase("acba","AMD")) { error("no request expected") })
    }
}
