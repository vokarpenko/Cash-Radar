package com.example.cash_radar

import org.junit.Assert.*
import org.junit.Test

class NotificationParserTest {
    private val time=1_800_000_000_000L
    @Test fun alfaParsesIncomingTransferAndSalary() {
        val transfer=NotificationParser.parse(NotificationParser.ALFA,"Уведомление","Перевод на сумму 50.00 RUR из Тест Банк от Иван И. по СБП.",time)!!
        assertEquals("credit",transfer.kind);assertEquals("50.00",transfer.amount);assertEquals("RUB",transfer.currency);assertNull(transfer.cardLast4);assertEquals("Перевод по СБП",transfer.merchant)
        val salary=NotificationParser.parse(NotificationParser.ALFA,"Пополнение +85 000 ₽","Карта ••1234. Зачисление зарплаты. Доступно 124 560,40 ₽",time)!!
        assertEquals("85000.00",salary.amount);assertEquals("1234",salary.cardLast4)
        assertNull(NotificationParser.parse(NotificationParser.ALFA,"Уведомление","Перевод на сумму 50.00 RUR из Тест Банк от Иван И. по СБП. Код 123456",time))
    }
    @Test fun alfaOwnTransferRequiresConfiguredRecipientMask() {
        val body="Списание со счёта 4*1234 Perevod на 10.00 RUR Получатель 791*5678 07.12.2026 21:53:33"
        val x=NotificationParser.parse(NotificationParser.ALFA,"Уведомление",body,time,"791*5678")!!
        assertEquals("own_transfer",x.kind);assertEquals("10.00",x.amount);assertEquals("1234",x.cardLast4)
        assertEquals("Перевод собственных средств",x.merchant);assertEquals("notification",x.timeSource)
        assertNull(NotificationParser.parse(NotificationParser.ALFA,"Уведомление",body,time))
        assertNull(NotificationParser.parse(NotificationParser.ALFA,"Уведомление",body,time,"791*0000"))
        assertNull(NotificationParser.parse(NotificationParser.ALFA,"Уведомление",body+" Код 123456",time,"791*5678"))
        assertNull(NotificationParser.parse(NotificationParser.ALFA,"Уведомление",body.replace("4*1234","4123412341231234"),time,"791*5678"))
    }
    @Test fun alfaRecognizesTransfersBetweenMaskedAccounts() {
        val title="-150 ₽. Перевод проведен"
        val body="Перевод 150,00 RUB со счета 4*1234 на счет 4*9876 проведен успешно"
        val x=NotificationParser.parse(NotificationParser.ALFA,title,body,time)!!
        assertEquals("own_accounts",x.kind);assertEquals("150.00",x.amount);assertEquals("1234",x.cardLast4);assertEquals("9876",x.targetLast4)
        assertNull(NotificationParser.parse(NotificationParser.ALFA,title,body.replace("150,00", "151,00"),time))
        assertNull(NotificationParser.parse(NotificationParser.ALFA,title,body.replace("4*9876", "4*1234"),time))
        assertNull(NotificationParser.parse(NotificationParser.ALFA,title,body.replace("успешно", "отклонен"),time))
    }
    @Test fun walletParsesOnlySanitizedFields() {
        val x=NotificationParser.parse(NotificationParser.WALLET,"Synthetic Shop","AMD 1,550.00 with Ameriabank Mastercard Standard ••1111",time)!!
        assertEquals("wallet",x.source);assertEquals("1550.00",x.amount);assertEquals("1111",x.cardLast4);assertEquals("notification",x.timeSource)
    }
    @Test fun walletParsesVisaStudentNotifications() {
        for (name in listOf("SAS Food Court", "SAS 10-1")) {
            val event = NotificationParser.parse(NotificationParser.WALLET, name, "AMD 4,360.00 with Visa Student_AMD ••1234", time)
            assertNotNull("Wallet notification must be recognized: $name", event)
            assertEquals("4360.00", event!!.amount)
            assertEquals("1234", event.cardLast4)
        }
    }
    @Test fun walletAcceptsDifferentCardNamesWithoutPersistingThem() {
        val labels = listOf("ACBA Everyday", "Ameria card", "МИР", "My card", "")
        for (label in labels) {
            val event = NotificationParser.parse(NotificationParser.WALLET, "Synthetic Shop", "AMD 42.00 with $label ••1234", time)
            assertNotNull("Expected payment for card label: $label", event)
            assertEquals("Synthetic Shop", event!!.merchant)
            assertEquals("1234", event.cardLast4)
        }
    }
    @Test fun walletStillRejectsSensitiveOrNonPaymentNotifications() {
        val prefix = "AMD 42.00 with "
        assertNull(NotificationParser.parse(NotificationParser.WALLET, "Synthetic Shop", prefix + "Card 12345678 ••1234", time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET, "Synthetic Shop", prefix + "verification code ••1234", time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET, "Payment declined", prefix + "ACBA card ••1234", time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET, "Synthetic Shop", "REFUNDED - " + prefix + "ACBA card ••1234", time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET, "Synthetic Shop", prefix + "Card https://example.test ••1234", time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET, "Synthetic Shop", "Your one-time code is 123456", time))
    }
    @Test fun ameriaParsesPurchaseAndTreatsCreditSeparately() {
        val x=NotificationParser.parse(NotificationParser.AMERIA,"АРКА транзакции","PURCHASE | 24,100.00 AMD | 5501***1111, | SYNTHETIC MARKET, AM | 17.11.2026 20:54 | BALANCE: 2,575.65 AMD",time)!!
        assertEquals("purchase",x.kind);assertEquals("24100.00",x.amount);assertEquals("SYNTHETIC MARKET, AM",x.merchant);assertEquals("1111",x.cardLast4);assertEquals("bank",x.timeSource)
        val credit=NotificationParser.parse(NotificationParser.AMERIA,"АРКА транзакции","CREDIT ACCOUNT | 5,000.00 AMD | 5501***1111, | SYNTHETIC BANK | 17.11.2026 20:57 | BALANCE: 7,575.65 AMD",time)!!
        assertEquals("credit",credit.kind)
        val hold=NotificationParser.parse(NotificationParser.AMERIA,"АРКА транзакции","PRE-PURCHASE | 3,289.60 AMD | 5501***1111, | SYNTHETIC DELIVERY, AM | 17.11.2026 20:57 | BALANCE: 7,575.65 AMD",time)!!
        assertEquals("pre_purchase",hold.kind)
    }
    @Test fun acbaDistinguishesHoldAndCompletionWithoutMerging() {
        val hold=NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PRE-PURCHASE 19,398.92 AMD 4355***2222, SYNTHETIC DELIVERY, AM 11.11.2026 22:47",time)!!
        val completion=NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PRE-PURCHASE COMPLETION 19,360.59 AMD 4355***2222, SYNTHETIC DELIVERY, AM 11.11.2026 23:28",time)!!
        assertEquals("pre_purchase",hold.kind);assertEquals("pre_purchase_completion",completion.kind);assertNotEquals(hold.amount,completion.amount)
    }
    @Test fun acbaParsesPurchaseWithSpacedAmountAndIsoDate() {
        val event=NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PURCHASE\n11 041.20 AMD\n4355********1234\nSYNTHETIC SHOP, ESP\n2026-12-04 11:35:15",time)!!
        assertEquals("purchase",event.kind);assertEquals("11041.20",event.amount);assertEquals("1234",event.cardLast4)
        assertEquals("SYNTHETIC SHOP, ESP",event.merchant);assertEquals("notification",event.timeSource);assertEquals(time,event.occurredAtMillis)
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PURCHASE 11 041.20 AMD 4355********1234 CODE 123456 2026-12-04 11:35:15",time))
    }
    @Test fun acbaParsesIsoHoldAndAtmWithdrawalButRejectsReversal() {
        val hold = NotificationParser.parse(NotificationParser.ACBA, "ACBA BANK", "PRE PURCHASE\n55 699.90 AMD\n4355********1234\nSYNTHETIC DELIVERY, ARM\n2026-12-30 17:43:17", time)!!
        assertEquals("pre_purchase", hold.kind)
        assertEquals("55699.90", hold.amount)
        assertEquals("bank", hold.timeSource)
        assertEquals("2026-12-30T13:43:17.000Z", NotificationParser.iso(hold.occurredAtMillis))
        val cash = NotificationParser.parse(NotificationParser.ACBA, "ACBA BANK", "ATM CASH\n300 000.00 AMD\n4355********1234\nSYNTHETIC ATM, ARM\n2026-12-30 18:23:54", time)!!
        assertEquals("cash_withdrawal", cash.kind)
        assertEquals("300000.00", cash.amount)
        assertEquals("notification", cash.timeSource)
        assertNull(NotificationParser.parse(NotificationParser.ACBA, "ACBA BANK", "ATM CASH REVERSAL\n300 000.00 AMD\n4355********1234\nSYNTHETIC ATM, ARM\n2026-12-30 18:23:54", time))
    }
    @Test fun acbaParsesCardTransferAndAccountMovements() {
        for ((label, kind) in listOf("C2C" to "card_transfer", "DEBIT ACCOUNT" to "account_debit", "CREDIT ACCOUNT" to "account_credit")) {
            val event=NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK", "$label\n1 001.00 AMD\n4355********1234\nACBA BANK, AM\n2026-12-06 14:09:10",time)!!
            assertEquals(kind,event.kind);assertEquals("1001.00",event.amount);assertEquals("1234",event.cardLast4);assertEquals(time,event.occurredAtMillis);assertEquals("notification",event.timeSource)
        }
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","C2C 100.00 AMD 4355123456781234 ACBA BANK, AM 2026-12-06 14:09:10",time))
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","C2C 100.00 AMD 4355********1234 CODE 123456 2026-12-06 14:09:10",time))
    }
    @Test fun rejectsMessagesOtpUnknownTruncatedAndFullCardNumbers() {
        assertFalse(NotificationParser.acceptsTitle(NotificationParser.ALFA,"Код подтверждения"))
        assertFalse(NotificationParser.acceptsTitle(NotificationParser.AMERIA,"Код для входа"))
        assertNull(NotificationParser.parse(NotificationParser.ALFA,"Уведомление","Код подтверждения: 123456",time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET,"Shop 123456","AMD 10.00 with Mastercard ••1111",time))
        assertNull(NotificationParser.parse(NotificationParser.WALLET,"Synthetic Shop","DECLINED - AMD 3,289.60 with Ameriabank Mastercard Standard ••1111",time))
        assertNull(NotificationParser.parse("com.google.android.apps.messaging","Synthetic sender","Your OTP for purchase is 123456",time))
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","OTP 123456 PRE-PURCHASE 10.00 AMD 4355***2222, SYNTHETIC SHOP 11.11.2026 22:47",time))
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PRE-PURCHASE 10.00 AMD 4355***2222, CODE 123456 11.11.2026 22:47",time))
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PRE-PURCHASE 10.00 AMD 4355***2222, 1234 5678 9012 3456 11.11.2026 22:47",time))
        assertNull(NotificationParser.parse(NotificationParser.AMERIA,"Исполнено","5,000.00 AMD перевод между своими счетами исполнен",time))
        assertNull(NotificationParser.parse(NotificationParser.AMERIA,"АРКА транзакции","PURCHASE | 1,000",time))
        assertNull(NotificationParser.parse(NotificationParser.ACBA,"ACBA BANK","PRE-PURCHASE 10.00 AMD 4355123412342222, SYNTHETIC SHOP 11.11.2026 22:47",time))
    }
    @Test fun sberAndRaiffeisenSbpNotifications() {
        val hash=NotificationParser.phoneHash("79991234567")
        val incoming=NotificationParser.parse(NotificationParser.RAIFFEISEN,"Пришел перевод на счет *2314","+ 5.00 ₽ от +79991234567, Имя Фамилия К. Теперь на счете 416.21 ₽",time,null,hash)!!
        assertEquals("raiffeisen",incoming.source);assertEquals("credit",incoming.kind);assertEquals("Перевод собственных средств",incoming.merchant);assertEquals("2314",incoming.cardLast4)
        val other=NotificationParser.parse(NotificationParser.RAIFFEISEN,"Пришел перевод на счет *2314","+ 5.00 ₽ от +79991234568, Имя К.",time,null,hash)!!
        assertEquals("Перевод по СБП",other.merchant)
        val outgoing=NotificationParser.parse(NotificationParser.RAIFFEISEN,"Перевели со счета *2314","-5.00 ₽ по номеру телефона +79991234567, Имя К.",time,null,hash)!!
        assertEquals("own_transfer",outgoing.kind);assertEquals("5.00",outgoing.amount)
        assertNull(NotificationParser.parse(NotificationParser.RAIFFEISEN,"Перевели со счета *2314","-5.00 ₽ по номеру телефона +79991234568, Имя К.",time,null,hash))
        val sber=NotificationParser.parse(NotificationParser.ALFA,"Перевод по СБП от ИМЯ ОТЧЕСТВО К.","+ 1 ₽ — Плат. счёт • • 8389 Перевод денежных средств",time)!!
        assertEquals("sber",sber.source);assertEquals("credit",sber.kind);assertEquals("8389",sber.cardLast4);assertEquals("Перевод по СБП",sber.merchant)
    }

}
