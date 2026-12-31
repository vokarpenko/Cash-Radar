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
            b:{"lastUpdated":1700000000000,"rates":{"GEL":{"CARD":{"sell":"145.55"},"CLEARING":{"sell":"144"}},"USD":{"CARD":"${'$'}d","CLEARING":{"sell":"361"}}}}
            c:{"lastUpdated":1700000000000,"rates":"${'$'}e"}
            d:{"buy":"351","sell":"359.50"}
            e:{"GEL":{"CASH":{"sell":"190"},"CLEARING":{"buy":"132","sell":"143.5"}},"CNY":{"CLEARING":{"buy":"50","sell":"55.50"}},"USD":{"CLEARING":{"sell":"360","buy":"355"}}}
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

    @Test fun gelOnlyNeedsAmountsAndIgnoresMerchantText() {
        val body = "PURCHASE\n30.78 GEL (4\u202f415.70 AMD)\n4355********1234\nwww.tpl.ge, GEO\n2026-12-31 15:13:07"
        fun parse(text: String) = NotificationParser.parse(NotificationParser.ACBA, "ACBA BANK", text, time)
        val event = requireNotNull(parse(body))
        assertEquals("30.78", event.amount)
        assertEquals("GEL", event.currency)
        assertEquals("4415.70", event.equivalentAmount)
        assertEquals("AMD", event.equivalentCurrency)
        assertEquals("Покупка в GEL", event.merchant)
        assertEquals("1234", event.cardLast4)
        val json = purchase("acba", "GEL").put("amount", event.amount)
            .put("equivalent_amount", event.equivalentAmount)
        assertFalse(NotificationRates.enrich(json) { error("bank amount must not be recalculated") })
        for (tail in listOf("www.tpl.ge/order?ref=abc", "https://www.tpl.ge", "www.shop1234.ge", "other text", "")) {
            val short = requireNotNull(parse("PURCHASE 30.78 GEL (4 415.70 AMD) $tail"))
            assertEquals("4415.70", short.equivalentAmount)
            assertEquals("Покупка в GEL", short.merchant)
            assertNull(short.cardLast4)
            assertEquals(time, short.occurredAtMillis)
        }
        assertEquals("30.78", parse("30.78 GEL")?.amount)
        assertNull(parse("PURCHASE 30.78 GEL DECLINED"))
        assertNull(parse("PURCHASE 30.78 GEL OTP 123456"))
        assertNull(parse("PURCHASE 0.00 GEL"))
        assertNull(parse("BALANCE: 30.78 GEL"))
        assertNull(parse("PURCHASE 30.78 GELATO"))
        assertNull(parse("PURCHASE 30.78 GEL (4 41.70 AMD)")?.equivalentAmount)
        val shortCredit = requireNotNull(NotificationParser.parse(NotificationParser.AMERIA,
            "ARKA transactions", "CREDIT ACCOUNT | 30.78 GEL", time))
        assertEquals("credit", shortCredit.kind)
        assertEquals("notification", shortCredit.timeSource)
        assertNull(shortCredit.cardLast4)
        val hold = requireNotNull(parse(body.replace("PURCHASE", "PRE PURCHASE").replace(" (4\u202f415.70 AMD)", "")))
        assertEquals("pre_purchase", hold.kind)
        assertNull(hold.equivalentAmount)
        val ameria = requireNotNull(NotificationParser.parse(NotificationParser.AMERIA, "ARKA transactions",
            "PURCHASE | 30.78 GEL (4,415.70 AMD) | 5501***1111, | SHOP, GEO | 17.11.2026 20:54", time))
        assertEquals("4415.70", ameria.equivalentAmount)
    }

    @Test fun gelUsesOnlyIssuingBankCardThenClearingQuote() {
        val rates = page
        fun event(bank: String) = purchase(bank, "GEL").put("amount", "30.78")
        val acba = event("acba")
        assertTrue(NotificationRates.enrich(acba) { rates })
        assertEquals("acba", acba.getString("rate_bank"))
        assertEquals("4480.03", acba.getString("equivalent_amount"))
        assertFalse(NotificationRates.enrich(acba) { error("frozen on retry") })
        val ameria = event("ameria")
        assertTrue(NotificationRates.enrich(ameria) { rates })
        assertEquals("ameria", ameria.getString("rate_bank"))
        assertEquals("4416.93", ameria.getString("equivalent_amount"))
        val credit = event("ameria").put("kind","credit")
        assertTrue(NotificationRates.enrich(credit) { rates })
        assertEquals("132", credit.getString("rate_value"))
        assertFalse(NotificationRates.enrich(event("acba")) { rates.replace("acba-bank", "other") })
        assertFalse(NotificationRates.enrich(event("ameria")) { rates.replace("ameriabank", "other") })
        val withdrawal = event("acba").put("kind", "cash_withdrawal")
        assertTrue(NotificationRates.enrich(withdrawal) { rates.replace("145.55","0") })
        assertEquals("144",withdrawal.getString("rate_value"))
    }
}
