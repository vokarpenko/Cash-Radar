import { getDocument } from "npm:pdfjs-dist@5.6.205/legacy/build/pdf.mjs";
import {
  type Category,
  ImportFormatError,
  type ImportItem,
  type ParsedImport,
} from "./parser.ts";

export type SberTextToken = { text: string; x: number; y: number };
const invalid = () =>
  new ImportFormatError(
    "Не удалось надёжно разобрать выписку Сбербанка. Проверьте файл.",
  );
const datePattern = /^\d{2}\.\d{2}\.\d{4}$/;
function isoDate(value: string): string {
  const [day, month, year] = value.split(".");
  const result = `${year}-${month}-${day}`;
  const date = new Date(`${result}T00:00:00Z`);
  if (
    !datePattern.test(value) || Number.isNaN(date.valueOf()) ||
    date.toISOString().slice(0, 10) !== result
  ) throw invalid();
  return result;
}
function money(value: string): bigint {
  const cleaned = value.replace(/[\s\u00a0\u202f]/g, "").replace("−", "-");
  const match = /^([+-]?)(\d{1,16}),(\d{2})$/.exec(cleaned);
  if (!match) throw invalid();
  const result = BigInt(match[2]) * 100n + BigInt(match[3]);
  return match[1] === "-" ? -result : result;
}
function decimal(value: bigint): string {
  const n = value < 0n ? -value : value;
  return `${n / 100n}.${(n % 100n).toString().padStart(2, "0")}`;
}

export async function parseSberPdf(
  bytes: Uint8Array,
  accountCurrency: string,
  categories: Category[],
): Promise<ParsedImport> {
  if (accountCurrency !== "RUB") {
    throw new ImportFormatError(
      "Для этой выписки Сбербанка выберите счёт в RUB.",
    );
  }
  let document;
  try {
    document = await getDocument({
      data: bytes,
      useSystemFonts: false,
      isEvalSupported: false,
      stopAtErrors: true,
    }).promise;
  } catch {
    throw invalid();
  }
  try {
    if (document.numPages < 1 || document.numPages > 100) throw invalid();
    const pages: SberTextToken[][] = [];
    for (let index = 1; index <= document.numPages; index++) {
      const content = await (await document.getPage(index)).getTextContent();
      if (content.items.length > 20000) throw invalid();
      pages.push(
        content.items.flatMap((item) =>
          "str" in item && item.str.trim()
            ? [{
              text: item.str.trim(),
              x: item.transform[4],
              y: item.transform[5],
            }]
            : []
        ),
      );
    }
    return parseSberText(pages, categories);
  } finally {
    await document.destroy();
  }
}

export function parseSberText(
  pages: SberTextToken[][],
  categories: Category[],
): ParsedImport {
  const first = pages[0];
  const title = first.find((t) => t.text.startsWith("Выписка по "))?.text ??
    "";
  const card = title.startsWith("Выписка по платёжному счёту");
  const deposit = title.startsWith("Выписка по счёту «");
  if (
    (!card && !deposit) ||
    !first.some((t) => t.text.includes("www.sberbank.ru")) ||
    !first.some((t) => t.text === "Российский рубль")
  ) throw invalid();
  const balances = first.filter((t) => t.text.startsWith("Остаток на "));
  if (balances.length !== 2) throw invalid();
  const summary = balances.map((label) => {
    const values = first.filter((t) =>
      t.x > 480 && Math.abs(t.y - label.y) < 3
    );
    if (values.length !== 1) throw invalid();
    return money(values[0].text);
  });
  const items: ImportItem[] = [];
  let change = 0n;
  let expectedBalance = summary[1];
  for (const page of pages) {
    const header = page.find((t) =>
      card
        ? t.text.startsWith("ДАТА ОПЕРАЦИИ")
        : t.text === "НАИМЕНОВАНИЕ ОПЕРАЦИИ"
    );
    if (!header) continue;
    const footer = page.find((t) =>
      t.text === "Дата формирования документа" ||
      t.text === "Продолжение на следующей странице"
    );
    const candidates = page.filter((t) =>
      t.x < 70 && t.y < header.y - 5 && (!footer || t.y > footer.y + 4) &&
      datePattern.test(t.text)
    );
    const dates = candidates.filter((t) =>
      !card ||
      page.some((other) =>
        other.x >= 90 && other.x < 140 && Math.abs(other.y - t.y) < 2 &&
        /^\d{2}:\d{2}$/.test(other.text)
      )
    );
    dates.sort((a, b) => b.y - a.y);
    for (let index = 0; index < dates.length; index++) {
      const row = dates[index];
      const nextY = dates[index + 1]?.y ?? (footer?.y ?? 90);
      const sameLine = page.filter((t) => Math.abs(t.y - row.y) < 2);
      const amounts = sameLine.filter((t) =>
        t.x >= (card ? 350 : 400) && t.x < (card ? 480 : 510)
      );
      if (amounts.length !== 1) throw invalid();
      const signed = money(amounts[0].text);
      const isCredit = amounts[0].text.startsWith("+");
      if (signed === 0n || (!card && isCredit === (signed < 0n))) {
        throw invalid();
      }
      const type = isCredit ? "income" : "expense";
      const delta = isCredit ? signed : -((signed < 0n) ? -signed : signed);
      const rowBalances = sameLine.filter((t) => t.x >= (card ? 480 : 510));
      if (
        rowBalances.length !== 1 ||
        money(rowBalances[0].text) !== expectedBalance
      ) {
        throw new ImportFormatError(
          "Остатки операций в выписке Сбербанка не сходятся. Импорт остановлен.",
        );
      }
      expectedBalance -= delta;
      change += delta;
      const categoryName = type === "income"
        ? "прочие доходы"
        : "прочие расходы";
      const fallback = categories.filter((c) =>
        c.kind === type && c.name.trim().toLowerCase() === categoryName
      );
      if (fallback.length !== 1) {
        throw new ImportFormatError(
          "Не найдена категория по умолчанию для выписки.",
        );
      }
      const descriptionParts = page.filter((t) =>
        t.x >= (card ? 150 : 110) && t.x < (card ? 350 : 245) &&
        t.y <= row.y + 2 && t.y > nextY + 2 && !t.text.startsWith("к/с ")
      )
        .sort((a, b) => b.y - a.y || a.x - b.x).map((t) => t.text);
      const description = descriptionParts.join(" ").replace(/\s+/g, " ")
        .trim();
      if (!description || description.length > 500) throw invalid();
      items.push({
        row_number: items.length + 2,
        transaction_date: isoDate(row.text),
        transaction_type: type,
        amount: decimal(signed),
        currency: "RUB",
        account_amount: decimal(signed),
        category_id: fallback[0].id,
        raw_description: description,
        raw_data: { statement_kind: card ? "card" : "deposit" },
      });
      if (items.length > 500) {
        throw new ImportFormatError(
          "Допускается не более 500 строк операций.",
        );
      }
    }
  }
  if (!items.length || summary[0] + change !== summary[1]) {
    throw new ImportFormatError(
      "Операции и остатки выписки Сбербанка не сходятся. Импорт остановлен.",
    );
  }
  return { items, errors: [], errorCount: 0 };
}
