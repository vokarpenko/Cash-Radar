package com.example.cash_radar

import org.json.JSONArray
import org.json.JSONObject
import java.math.BigDecimal
import java.math.RoundingMode
import java.net.HttpURLConnection
import java.net.URL

/** The worker has a device credential, not a Supabase user session.
 * Only the public banks page is requested, without any event parameters. */
internal object NotificationRates {
    private const val PAGE = "https://www.rate.am/ru/armenian-dram-exchange-rates/banks"
    private const val MAX_SIZE = 4_000_000
    private val quoteFormat = Regex("""[0-9]{1,8}(?:\.[0-9]{1,8})?""")
    private val record = Regex("[0-9a-f]+")
    private val currencies = setOf("USD", "CNY", "EUR", "RUB", "GEL")
    private val purchases = setOf("purchase", "pre_purchase", "pre_purchase_completion")

    data class Quote(val bank: String, val rate: BigDecimal, val timestamp: Long)

    fun enrich(event: JSONObject, fetch: () -> String = ::download): Boolean {
        val source = event.optString("source")
        val currency = event.optString("currency")
        val kind = event.optString("kind")
        val gelWithdrawal = source == "acba" && kind == "cash_withdrawal" && currency == "GEL"
        if (event.has("equivalent_amount") || currency !in currencies ||
            (source != "acba" && source != "ameria") ||
            (kind !in purchases && !gelWithdrawal && !(source == "ameria" && kind == "credit"))) return false
        val quote = parse(fetch(), source, currency, kind == "credit") ?: return false
        val amount = event.getString("amount").toBigDecimal().multiply(quote.rate)
            .setScale(2, RoundingMode.HALF_UP)
        if (amount.signum() <= 0 || amount >= BigDecimal("1000000000000000000")) return false
        event.put("equivalent_amount", amount.toPlainString())
            .put("equivalent_currency", "AMD")
            .put("rate_bank", quote.bank)
            .put("rate_value", quote.rate.toPlainString())
            .put("rate_at", NotificationParser.iso(quote.timestamp))
        return true
    }

    // Rate.am embeds its bank data as linked Next.js records. Read JSON only.
    fun parse(html: String, source: String, currency: String, credit: Boolean): Quote? {
        val chunks = StringBuilder()
        val prefix = "self.__next_f.push("
        for (script in html.split("</script>")) {
            val start = script.indexOf(prefix + "[1,\"")
            if (start < 0) continue
            val json = script.substring(start + prefix.length).substringBeforeLast(')')
            chunks.append(JSONArray(json).getString(1))
        }
        val records = mutableMapOf<String, JSONObject>()
        for (line in chunks.lineSequence()) {
            val id = line.substringBefore(':')
            if (record.matches(id) && line.startsWith("$id:{")) {
                val value = runCatching { JSONObject(line.substringAfter(':')) }.getOrNull()
                if (value != null) records[id] = value
            }
        }
        fun obj(value: Any?): JSONObject? = when {
            value is JSONObject -> value
            value is String && value.startsWith('$') -> records[value.drop(1)]
            else -> null
        }
        val key = if (currency == "RUB") "RUR" else currency
        val side = if (credit) "buy" else "sell"
        val banks = when (source) {
            "acba" -> if (currency == "GEL") listOf("acba") else listOf("acba", "ameria")
            "ameria" -> listOf("ameria")
            else -> return null
        }
        for (bank in banks) {
            val name = if (bank == "acba") "acba-bank" else "ameriabank"
            for (map in records.values) {
                val info = obj(map.opt(name)) ?: continue
                val updated = info.optLong("lastUpdated", 0)
                if (updated !in 946684800000L..(System.currentTimeMillis() + 86400000L)) continue
                val prices = obj(obj(info.opt("rates"))?.opt(key)) ?: continue
                for (mode in listOf("CARD", "CLEARING")) {
                    val raw = obj(prices.opt(mode))?.optString(side) ?: continue
                    if (!quoteFormat.matches(raw)) continue
                    val rate = raw.toBigDecimal()
                    if (rate.signum() > 0) return Quote(bank, rate, updated)
                }
            }
        }
        return null
    }

    private fun download(): String {
        val connection = URL(PAGE).openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.useCaches = false
            connection.connectTimeout = 5000
            connection.readTimeout = 7000
            check(connection.responseCode == 200 && connection.contentLength <= MAX_SIZE)
            return connection.inputStream.bufferedReader(Charsets.UTF_8).use { reader ->
                val result = StringBuilder()
                val buffer = CharArray(8192)
                while (true) {
                    val read = reader.read(buffer)
                    if (read < 0) break
                    check(result.length + read <= MAX_SIZE)
                    result.append(buffer, 0, read)
                }
                result.toString()
            }
        } finally {
            connection.disconnect()
        }
    }
}
