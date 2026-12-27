import {
  detectFormat,
  ImportFormatError,
  raiffeisenHeader,
} from "../functions/import-statement/parser.ts";
import { parseRaiffeisenCsv } from "../functions/import-statement/raiffeisen.ts";

const categories = [
  { id: "i", name: "Прочие доходы", kind: "income" },
  { id: "e", name: "Прочие расходы", kind: "expense" },
];
const encode = (rows: string[]) =>
  new TextEncoder().encode([raiffeisenHeader.join(";"), ...rows].join("\n"));
const credit =
  '"02.09.2026 15:52";"03.09.2026";"";"1 200,50";"";"RUB";"1 200,50";"";"RUB";"Тест; перевод";""';
const foreign =
  '"03.09.2026 12:05";"04.09.2026";"123";"";"10,50";"USD";"";"950,25";"RUB";"Покупка ""Магазин""";"**1111"';
Deno.test("Raiffeisen parses direction, amounts in both currencies and quoted CSV", () => {
  const bytes = encode([credit, foreign]);
  if (detectFormat(bytes) !== "raiffeisen_csv") throw Error("Incorrect format");
  const result = parseRaiffeisenCsv(bytes, "RUB", categories);
  if (result.errorCount || result.items.length !== 2) {
    throw Error("Invalid rows");
  }
  const [a, b] = result.items;
  if (
    a.transaction_type !== "income" || a.amount !== "1200.50" ||
    a.raw_data.operation_time !== "15:52" ||
    a.raw_data.posting_date !== "2026-09-03" ||
    a.raw_description !== "Тест; перевод" ||
    a.raw_data.bank_operation_code !== ""
  ) throw Error("Invalid income");
  if (
    b.transaction_type !== "expense" || b.currency !== "USD" ||
    b.amount !== "10.50" || b.account_amount !== "950.25" ||
    b.raw_description !== 'Покупка "Магазин"'
  ) throw Error("Invalid expense");
});
Deno.test("Raiffeisen blocks malformed and inconsistent amounts", () => {
  for (
    const row of [
      credit.replace("1 200,50", "0,00"),
      credit.replace('"RUB";"Тест', '"USD";"Тест'),
      credit.replace("15:52", "24:00"),
      credit.replace("02.09.2026", "31.02.2026"),
      credit.replace('"";"RUB";"Тест', '"1,00";"RUB";"Тест'),
    ]
  ) {
    const result = parseRaiffeisenCsv(encode([row]), "RUB", categories);
    if (result.errorCount !== 1 || result.items.length) {
      throw Error("Invalid row accepted");
    }
  }
});
Deno.test("Raiffeisen rejects invalid headers and broken CSV quoting", () => {
  for (
    const input of [
      new TextEncoder().encode("random;header\n1;2"),
      encode([credit + '"']),
    ]
  ) {
    try {
      parseRaiffeisenCsv(input, "RUB", categories);
    } catch (error) {
      if (error instanceof ImportFormatError) continue;
      throw error;
    }
    throw Error("Malformed file accepted");
  }
});
