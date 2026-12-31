package com.example.cash_radar

import java.math.BigDecimal
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone

/** Strictly parses known transaction layouts. It never returns notification text. */
object NotificationParser {
    const val WALLET = "com.google.android.apps.walletnfcrel"
    const val AMERIA = "com.banqr.ameriabank"
    const val ACBA = "am.acba.ACBA_Mobile"
    const val ALFA = "ru.alfabank.mobile.android"
    const val SBER = "ru.sberbankmobile"
    const val RAIFFEISEN = "ru.raiffeisennews"
    val allowedPackages = setOf(WALLET, AMERIA, ACBA, ALFA, SBER, RAIFFEISEN)
    private val sensitive = Regex("(?iu)(\\botp\\b|one[ -]?time|pass(?:word|code)|verification|authentication|security code|\\bcode\\b|\\bкод\\b|одноразов|парол|подтверждени[ея]|вход в (?:аккаунт|приложение))")
    private val currency = "(AMD|RUB|USD|EUR)"
    private val money = "([0-9]{1,3}(?:,[0-9]{3})*(?:\\.[0-9]{1,2})?|[0-9]{1,16}(?:\\.[0-9]{1,2})?)"
    private val maskedCard = "[0-9]{4}\\*{3}([0-9]{4}),?"
    private val bankDate = "([0-9]{2}\\.[0-9]{2}\\.[0-9]{4} [0-9]{2}:[0-9]{2})"
    private val wallet = Regex("(?i)^$currency\\s+$money\\s+with\\s+(.{0,120}?)[•·*]{1,4}\\s*([0-9]{4})$")
    private val nonPurchase = Regex("(?iu)(\\bdeclined\\b|\\bfailed\\b|\\brejected\\b|\\brefund(?:ed)?\\b|\\breversal\\b|\\bcancell?ed\\b|отклон|отказ|возврат|отмен[аё]|не прош[её]л)")
    private val cardMoney = """([0-9]{1,3}(?: [0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]{1,2})?|[0-9]{1,16}(?:\.[0-9]{1,2})?)"""
    private val cardAmount = """$cardMoney\s+(AMD|RUB|USD|EUR|CNY)(?:\s*\(\s*$cardMoney\s+$currency\s*\))?"""
    private val ameria = Regex("""(?i)^(PRE-PURCHASE|PURCHASE|CREDIT ACCOUNT)\s*\|\s*$cardAmount\s*\|\s*$maskedCard\s*\|\s*(.{2,120}?)\s*\|\s*$bankDate(?:\s*\|\s*BALANCE:.*)?$""")
    private val acba = Regex("""(?i)^(PRE-PURCHASE COMPLETION|PRE-PURCHASE)\s+$cardAmount\s+$maskedCard\s+(.{2,120}?)\s+$bankDate$""")
    private val acbaPurchase = Regex("""(?i)^(PURCHASE|PRE PURCHASE|ATM CASH)\s+$cardAmount\s+[0-9]{4}\*{3,12}([0-9]{4})\s+(.{2,120}?)\s+([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})$""")
    private val acbaTransfer = Regex("(?i)^(C2C|DEBIT ACCOUNT|CREDIT ACCOUNT)\\s+([0-9]{1,3}(?: [0-9]{3})+(?:\\.[0-9]{1,2})?|[0-9]{1,16}(?:\\.[0-9]{1,2})?)\\s+$currency\\s+[0-9]{4}\\*{3,12}([0-9]{4})\\s+(.{2,120}?)\\s+([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2})$")
    private val sberTitle = Regex("(?iu)^Перевод по СБП от .{2,120}$")
    private val sberBody = Regex("(?iu)^\\+\\s*([0-9 ]+(?:[.,][0-9]{1,2})?)\\s*₽\\s*[—-]\\s*.{1,100}?(?:[•·*]\\s*){1,4}([0-9]{4})(?:\\s+.{0,200})?$")
    private val raiffIncomingTitle = Regex("(?iu)^Приш[её]л перевод на сч[её]т\\s*\\*([0-9]{4})$")
    private val raiffOutgoingTitle = Regex("(?iu)^Перевели со сч[её]та\\s*\\*([0-9]{4})$")
    private val raiffIncoming = Regex("(?iu)^\\+\\s*([0-9 ]+(?:[.,][0-9]{1,2})?)\\s*₽\\s+от\\s+\\+?([0-9]{11,15})(?:,\\s*.{1,300})?$")
    private val raiffOutgoing = Regex("(?iu)^-\\s*([0-9 ]+(?:[.,][0-9]{1,2})?)\\s*₽\\s+по номеру телефона\\s+\\+?([0-9]{11,15})(?:,\\s*.{1,300})?$")
    private val raiffAccountDebit = Regex("(?iu)^-\\s*([0-9 ]+(?:[.,][0-9]{1,2})?)\\s*₽\\.\\s*Теперь на сч[её]те\\s+[0-9 ]+(?:[.,][0-9]{1,2})?\\s*₽$")
    internal fun phoneHash(digits:String):String = java.security.MessageDigest.getInstance("SHA-256").digest(digits.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    private val alfaTransfer = Regex("(?i)^Перевод на сумму ([0-9]+(?:[.,][0-9]{1,2})?) (?:RUR|RUB|₽) из .{2,120} от .{2,120} по СБП\\.$")
    private val alfaOwnTransfer = Regex("(?iu)^Списание со сч[её]та\\s+[0-9]\\*+([0-9]{4})\\s+Perevod на ([0-9]+(?:[.,][0-9]{1,2})?)\\s+(?:RUR|RUB)\\s+Получатель\\s+([0-9]{3}\\*+[0-9]{4})\\s+([0-9]{2}\\.[0-9]{2}\\.[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2})$")
    private val alfaAccountsTitle = Regex("(?iu)^-([0-9 ]+(?:[.,][0-9]{1,2})?)\\s*₽\\.\\s*Перевод провед[её]н$")
    private val alfaAccountsBody = Regex("(?iu)^Перевод\\s+([0-9 ]+(?:[.,][0-9]{1,2})?)\\s+RUB\\s+со сч[её]та\\s+[0-9]\\*+([0-9]{4})\\s+на сч[её]т\\s+[0-9]\\*+([0-9]{4})\\s+провед[её]н успешно$")
    private val alfaSalary = Regex("(?i)^Пополнение \\+([0-9 ]+(?:[.,][0-9]{1,2})?)\\s*₽$")
    private val alfaSalaryBody = Regex("(?i)^Карта [•·*]{1,4}([0-9]{4})\\. Зачисление зарплаты\\. Доступно [0-9 ,\\.]+\\s*₽$")
    fun acceptsTitle(packageName:String, title:String?):Boolean {
        if (title == null || title.length > 500 || sensitive.containsMatchIn(title)) return false
        val t = title.trim()
        return when (packageName) {
            WALLET -> t.isNotEmpty()
            AMERIA -> t.equals("АРКА транзакции", true) || t.equals("ARKA transactions", true)
            ACBA -> t.equals("ACBA BANK", true)
            ALFA -> t.equals("Уведомление", true) || alfaSalary.matches(t) || alfaAccountsTitle.matches(t) || sberTitle.matches(t)
            SBER -> sberTitle.matches(t)
            RAIFFEISEN -> raiffIncomingTitle.matches(t) || raiffOutgoingTitle.matches(t) || sberTitle.matches(t)
            else -> false
        }
    }
    data class Event(val source:String, val kind:String, val amount:String, val currency:String, val merchant:String, val cardLast4:String?, val occurredAtMillis:Long, val timeSource:String, val targetLast4:String? = null,
        val equivalentAmount:String? = null, val equivalentCurrency:String? = null)

    // GEL notifications can be truncated immediately after the amount. Read only
    // the operation prefix, bank equivalent and (if available) the masked card.
    private val gelAmount = Regex(
        """(?i)^(?:(PRE[- ]PURCHASE(?: COMPLETION)?|PURCHASE|ATM CASH|CREDIT ACCOUNT)(?:\s*\|\s*|\s+))?""" +
            """$cardMoney\s*GEL(?=[\s(|]|$)(?:\s*\(\s*$cardMoney\s+$currency\s*\))?""" +
            """(?:[\s|]+[0-9]{4}\*{3,12}([0-9]{4})(?=[\s,|]|$))?"""
    )

    private fun gelEvent(bank: String, values: List<String>, posted: Long): Event? {
        val (kind, label) = when (values[1].uppercase(Locale.ROOT)) {
            "PRE PURCHASE", "PRE-PURCHASE" -> "pre_purchase" to "Холд в GEL"
            "PRE PURCHASE COMPLETION", "PRE-PURCHASE COMPLETION" ->
                if (bank == ACBA) "pre_purchase_completion" to "Завершение холда в GEL" else return null
            "ATM CASH" -> if (bank == ACBA) "cash_withdrawal" to "Снятие наличных в GEL" else return null
            "CREDIT ACCOUNT" -> if (bank == AMERIA) "credit" to "Зачисление в GEL" else return null
            else -> "purchase" to "Покупка в GEL"
        }
        val original = amount(values[2].replace(" ", "")) ?: return null
        val equivalent = amount(values[3].replace(" ", ""))
        return Event(
            if (bank == ACBA) "acba" else "ameria", kind, original, "GEL", label,
            values[5].ifEmpty { null }, posted, "notification",
            equivalentAmount = equivalent,
            equivalentCurrency = equivalent?.let { values[4].uppercase(Locale.ROOT) }
        )
    }

    private fun cardEvent(source: String, kind: String, match: MatchResult, posted: Long? = null): Event? {
        val values = match.groupValues
        val code = values[3].uppercase(Locale.ROOT)
        val original = amount(values[2].replace(" ", "")) ?: return null
        val equivalent = if (values[4].isEmpty()) null else amount(values[4].replace(" ", "")) ?: return null
        val target = values[5].uppercase(Locale.ROOT).ifEmpty { null }
        if (code == target && equivalent != original) return null
        return Event(source, kind, original, code, merchant(values[7]) ?: return null, values[6],
            posted ?: date(values[8]) ?: return null, if (posted == null) "bank" else "notification",
            equivalentAmount = equivalent.takeUnless { target == code },
            equivalentCurrency = target.takeUnless { target == code })
    }

    private fun amount(value:String):String? {
        val plain = value.replace(",", "")
        return try {
            val n=BigDecimal(plain)
            if (n.signum()<=0 || n >= BigDecimal("1000000000000000000") || n.scale()>2) null else n.setScale(2).toPlainString()
        } catch (_:NumberFormatException) { null }
    }
    private fun merchant(value:String):String? {
        val x=value.trim().replace(Regex("\\s+")," ")
        if(x.length !in 2..120 || x.count { it in '0'..'9' } >= 4 || Regex("(?i)https?://|www\\.|@").containsMatchIn(x) || sensitive.containsMatchIn(x)) return null
        return x
    }
    private fun date(value:String):Long? = try {
        val format=SimpleDateFormat("dd.MM.yyyy HH:mm",Locale.US)
        format.isLenient=false
        format.parse(value)?.time
    } catch (_:Exception) { null }
    fun parse(packageName:String, title:String?, body:String?, postedAtMillis:Long, sbpRecipientMask:String? = null, sbpPhoneHash:String? = null):Event? {
        if(!acceptsTitle(packageName, title) || title == null || body == null || body.length>2000) return null
        if(sensitive.containsMatchIn(title) || sensitive.containsMatchIn(body)) return null
        val t=title.trim(); val text=body.trim().replace('\u00a0', ' ').replace('\u202f', ' ').replace(Regex("\\s+")," ")
        if(postedAtMillis<=0) return null
        if (packageName == ACBA || packageName == AMERIA) {
            gelAmount.find(text)?.let {
                if (nonPurchase.containsMatchIn(text)) return null
                return gelEvent(packageName, it.groupValues, postedAtMillis)
            }
        }
        // Sber notifications may also be relayed by the bank app that sent the transfer.
        if (packageName in setOf(SBER, ALFA, RAIFFEISEN) && sberTitle.matches(t)) {
            val m=sberBody.matchEntire(text) ?: return null
            return Event("sber", "credit", amount(m.groupValues[1].replace(" ", "").replace(',', '.')) ?: return null, "RUB", "Перевод по СБП", m.groupValues[2], postedAtMillis, "notification")
        }
        if (packageName == RAIFFEISEN) {
            val incoming=raiffIncomingTitle.matchEntire(t)
            val outgoing=raiffOutgoingTitle.matchEntire(t)
            val debit=if (outgoing != null) raiffAccountDebit.matchEntire(text) else null
            if (debit != null) {
                return Event("raiffeisen", "account_debit", amount(debit.groupValues[1].replace(" ", "").replace(',', '.')) ?: return null, "RUB", "Перевод со счёта", outgoing!!.groupValues[1], postedAtMillis, "notification")
            }
            val match=if (incoming != null) raiffIncoming.matchEntire(text) else raiffOutgoing.matchEntire(text)
            if (match == null || (incoming == null && outgoing == null)) return null
            val own=sbpPhoneHash != null && phoneHash(match.groupValues[2]) == sbpPhoneHash
            if (outgoing != null && !own) return null
            val last4=(incoming ?: outgoing!!).groupValues[1]
            return Event("raiffeisen", if (incoming != null) "credit" else "own_transfer", amount(match.groupValues[1].replace(" ", "").replace(',', '.')) ?: return null, "RUB", if (own) "Перевод собственных средств" else "Перевод по СБП", last4, postedAtMillis, "notification")
        }
        return when(packageName) {
            WALLET -> {
                if (nonPurchase.containsMatchIn(t) || nonPurchase.containsMatchIn(text)) return null
                val m=wallet.matchEntire(text) ?: return null
                val cardLabel = m.groupValues[3]
                if (cardLabel.count { it in '0'..'9' } >= 4 || Regex("(?i)https?://|www\\.|@").containsMatchIn(cardLabel)) return null
                Event("wallet","purchase",amount(m.groupValues[2]) ?: return null,m.groupValues[1].uppercase(Locale.ROOT),merchant(t) ?: return null,m.groupValues[4],postedAtMillis,"notification")
            }
            AMERIA -> {
                if(!t.equals("АРКА транзакции",true) && !t.equals("ARKA transactions",true)) return null
                val m=ameria.matchEntire(text) ?: return null
                val kind = when(m.groupValues[1].uppercase(Locale.ROOT)) { "PURCHASE" -> "purchase"; "PRE-PURCHASE" -> "pre_purchase"; else -> "credit" }
                cardEvent("ameria", kind, m)
            }
            ACBA -> {
                if(!t.equals("ACBA BANK",true)) return null
                val transfer=acbaTransfer.matchEntire(text)
                if (transfer != null) {
                    val format=SimpleDateFormat("yyyy-MM-dd HH:mm:ss",Locale.US).apply { isLenient=false }
                    try { format.parse(transfer.groupValues[6]) ?: return null } catch (_:Exception) { return null }
                    merchant(transfer.groupValues[5]) ?: return null
                    val kind=when(transfer.groupValues[1].uppercase(Locale.ROOT)) { "C2C" -> "card_transfer"; "DEBIT ACCOUNT" -> "account_debit"; else -> "account_credit" }
                    val label=when(kind) { "card_transfer" -> "Перевод с карты на карту"; "account_debit" -> "Списание с карты ACBA"; else -> "Зачисление на карту ACBA" }
                    return Event("acba",kind,amount(transfer.groupValues[2].replace(" ","")) ?: return null,transfer.groupValues[3].uppercase(Locale.ROOT),label,transfer.groupValues[4],postedAtMillis,"notification")
                }
                val purchase=acbaPurchase.matchEntire(text)
                if (purchase != null) {
                    val format=SimpleDateFormat("yyyy-MM-dd HH:mm:ss",Locale.US).apply { isLenient=false }
                    try { format.parse(purchase.groupValues[8]) ?: return null } catch (_:Exception) { return null }
                    val kind = when (purchase.groupValues[1].uppercase(Locale.ROOT)) {
                        "PRE PURCHASE" -> "pre_purchase"
                        "ATM CASH" -> "cash_withdrawal"
                        else -> "purchase"
                    }
                    if (kind == "pre_purchase") {
                        // ACBA's ISO timestamp is local Armenian time and carries no offset.
                        format.timeZone = TimeZone.getTimeZone("Asia/Yerevan")
                        val bankTime = format.parse(purchase.groupValues[8])?.time ?: return null
                        return cardEvent("acba", kind, purchase, bankTime)?.copy(timeSource = "bank")
                    }
                    return cardEvent("acba", kind, purchase, postedAtMillis)
                }
                val m=acba.matchEntire(text) ?: return null
                cardEvent("acba", if (m.groupValues[1].equals("PRE-PURCHASE", true)) "pre_purchase" else "pre_purchase_completion", m)
            }
            ALFA -> {
                val accountsTitle = alfaAccountsTitle.matchEntire(t)
                if (accountsTitle != null) {
                    val accounts = alfaAccountsBody.matchEntire(text) ?: return null
                    val titleAmount = amount(accountsTitle.groupValues[1].replace(" ", "").replace(',', '.')) ?: return null
                    val bodyAmount = amount(accounts.groupValues[1].replace(" ", "").replace(',', '.')) ?: return null
                    if (titleAmount != bodyAmount || accounts.groupValues[2] == accounts.groupValues[3]) return null
                    return Event("alfa", "own_accounts", bodyAmount, "RUB", "Перевод между своими счетами", accounts.groupValues[2], postedAtMillis, "notification", accounts.groupValues[3])
                }
                val outgoing = if (t.equals("Уведомление", true)) alfaOwnTransfer.matchEntire(text) else null
                if (outgoing != null) {
                    val recipient = outgoing.groupValues[3].replace(Regex("\\*+"), "*")
                    if (sbpRecipientMask == null || recipient != sbpRecipientMask) return null
                    val timestamp = SimpleDateFormat("dd.MM.yyyy HH:mm:ss", Locale.US).apply { isLenient = false }
                    try { timestamp.parse(outgoing.groupValues[4]) ?: return null } catch (_:Exception) { return null }
                    return Event("alfa", "own_transfer", amount(outgoing.groupValues[2].replace(',', '.')) ?: return null, "RUB", "Перевод собственных средств", outgoing.groupValues[1], postedAtMillis, "notification")
                }
                val transfer = if (t.equals("Уведомление", true)) alfaTransfer.matchEntire(text) else null
                if (transfer != null) {
                    Event("alfa", "credit", amount(transfer.groupValues[1].replace(',', '.')) ?: return null, "RUB", "Перевод по СБП", null, postedAtMillis, "notification")
                } else {
                    val salary = alfaSalary.matchEntire(t) ?: return null
                    val bodyMatch = alfaSalaryBody.matchEntire(text) ?: return null
                    Event("alfa", "credit", amount(salary.groupValues[1].replace(" ", "").replace(',', '.')) ?: return null, "RUB", "Зачисление зарплаты", bodyMatch.groupValues[1], postedAtMillis, "notification")
                }
            }
            else -> null
        }
    }
    fun iso(millis:Long):String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",Locale.US).apply { timeZone=TimeZone.getTimeZone("UTC") }.format(java.util.Date(millis))
}
