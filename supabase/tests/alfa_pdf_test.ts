import { parseAlfaPdfText } from "../functions/import-statement/alfa-pdf.ts";
import { ImportFormatError } from "../functions/import-statement/parser.ts";

const categories = [
  { id: "income", kind: "income", name: "Прочие доходы" },
  { id: "expense", kind: "expense", name: "Прочие расходы" },
];
const token = (text: string, x: number, y: number) => ({ text, x, y });
function fixture() {
  return [[
    token("Выписка по счету", 28, 710),
    token("АО «АЛЬФА-БАНК»", 52, 102),
    token("Уполномоченное лицо", 371, 112),
    token("Входящий остаток", 312, 662),
    token("100,00 RUR", 500, 662),
    token("Поступления", 316, 645),
    token("50,00 RUR", 500, 645),
    token("Расходы", 316, 628),
    token("30,00 RUR", 500, 628),
    token("Исходящий остаток", 312, 611),
    token("120,00 RUR", 500, 611),
    token("Дата проводки", 27, 466),
    token("01.11.2026", 27, 444),
    token("CRD_123", 96, 444),
    token("Покупка", 188, 444),
    token("MCC5411", 188, 435),
    token("-30,00 RUR", 510, 444),
    token("02.11.2026", 27, 410),
    token("CREDIT_1", 96, 410),
    token("Пополнение", 188, 410),
    token("50,00 RUR", 510, 410),
  ]];
}
Deno.test("Alfa PDF parses signed transactions and verifies totals", () => {
  const result = parseAlfaPdfText(fixture(), "RUB", categories);
  if (
    result.items.length !== 2 || result.items[0].amount !== "30.00" ||
    result.items[0].raw_data.mcc !== "5411" ||
    result.items[1].transaction_type !== "income"
  ) throw Error("Incorrect transactions");
});
Deno.test("Alfa PDF rejects missing operations and wrong currency", () => {
  const pages = fixture();
  pages[0] = pages[0].filter((t) => t.text !== "50,00 RUR" || t.y !== 410);
  for (const [p, currency] of [[pages, "RUB"], [fixture(), "USD"]] as const) {
    try {
      parseAlfaPdfText(p, currency, categories);
      throw Error("Accepted invalid document");
    } catch (e) {
      if (!(e instanceof ImportFormatError)) throw e;
    }
  }
});

Deno.test("Alfa PDF excludes signature text but preserves the last multiline description", () => {
  const pages = fixture();
  const page = pages[0];
  page.push(token("Текст операции", 188, 136));
  page.push(token("Сотрудник банка", 388, 123));
  page.push(token("03.11.2026", 27, 145));
  page.push(token("CREDIT_2", 96, 145));
  page.push(token("Перевод", 188, 145));
  page.push(token("10,00 RUR", 510, 145));
  page.find((t) => t.text === "50,00 RUR" && t.y === 645)!.text = "60,00 RUR";
  page.find((t) => t.text === "120,00 RUR")!.text = "130,00 RUR";
  const last = parseAlfaPdfText(pages, "RUB", categories).items.at(-1)!;
  if (last.raw_description !== "Перевод Текст операции") {
    throw Error("Footer included or operation text lost");
  }
});

Deno.test("Alfa PDF rejects pages without a recognizable signature boundary", () => {
  const pages = fixture();
  pages[0] = pages[0].filter((t) => t.text !== "Уполномоченное лицо");
  try {
    parseAlfaPdfText(pages, "RUB", categories);
    throw Error("Missing signature boundary accepted");
  } catch (e) {
    if (!(e instanceof ImportFormatError)) throw e;
  }
});
