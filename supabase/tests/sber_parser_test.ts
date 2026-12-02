import {
  parseSberText,
  type SberTextToken,
} from "../functions/import-statement/sber.ts";
import { ImportFormatError } from "../functions/import-statement/parser.ts";

const categories = [
  { id: "expense", kind: "expense", name: "Прочие расходы" },
  { id: "income", kind: "income", name: "Прочие доходы" },
];
const token = (text: string, x: number, y: number): SberTextToken => ({
  text,
  x,
  y,
});
function page(card: boolean): SberTextToken[] {
  return [
    token("www.sberbank.ru", 190, 814),
    token(
      card ? "Выписка по платёжному счёту" : "Выписка по счёту «Вклад»",
      48,
      762,
    ),
    token("Российский рубль", 198, 641),
    token("Остаток на 01.11.2026", 352, 689),
    token("100,00", 519, 689),
    token("Остаток на 30.11.2026", 352, 611),
    token("120,00", 519, 611),
    token(
      card ? "ДАТА ОПЕРАЦИИ (МСК)" : "НАИМЕНОВАНИЕ ОПЕРАЦИИ",
      card ? 45 : 112,
      504,
    ),
    token("20.11.2026", 48, 469),
    ...(card ? [token("12:30", 102, 469)] : []),
    token(card ? "Прочие операции" : "Зачисление", card ? 152 : 112, 469),
    token("+20,00", 445, 469),
    token("120,00", 524, 469),
    token("Дата формирования документа", 48, 240),
  ];
}
Deno.test("Sber parses card and deposit transaction and reconciles balances", () => {
  for (const card of [true, false]) {
    const result = parseSberText([page(card)], categories);
    if (
      result.items.length !== 1 || result.items[0].amount !== "20.00" ||
      result.items[0].transaction_type !== "income"
    ) throw Error("Unexpected Sber row");
  }
});
Deno.test("Sber blocks inconsistent balances", () => {
  const tokens = page(true);
  tokens.find((item) => item.text === "120,00" && item.y === 611)!.text =
    "121,00";
  try {
    parseSberText([tokens], categories);
  } catch (error) {
    if (error instanceof ImportFormatError) return;
    throw error;
  }
  throw Error("Unreconciled statement accepted");
});

Deno.test("Sber blocks a wrong balance on an operation", () => {
  const tokens = page(true);
  tokens.find((item) => item.text === "120,00" && item.y === 469)!.text =
    "119,00";
  try {
    parseSberText([tokens], categories);
  } catch (error) {
    if (error instanceof ImportFormatError) return;
    throw error;
  }
  throw Error("Statement with inconsistent row balance accepted");
});
