import { getDocument } from "npm:pdfjs-dist@4.2.67/legacy/build/pdf.mjs";
import {
  type Category,
  ImportFormatError,
  type ImportItem,
  type ParsedImport,
} from "./parser.ts";

type Token = { text: string; x: number; y: number };
const invalid = () =>
  new ImportFormatError(
    "Не удалось надёжно разобрать PDF-выписку Альфа-Банка. Проверьте файл.",
  );
const datePattern = /^\d{2}\.\d{2}\.\d{4}$/;
function isoDate(text: string): string {
  if (!datePattern.test(text)) throw invalid();
  const [day, month, year] = text.split(".");
  const result = `${year}-${month}-${day}`;
  const value = new Date(`${result}T00:00:00Z`);
  if (
    result < "1900-01-01" || result > "2100-12-31" ||
    Number.isNaN(value.valueOf()) || value.toISOString().slice(0, 10) !== result
  ) throw invalid();
  return result;
}
function money(text: string, currency: string): bigint {
  const match =
    /^([+-]?)(\d{1,3}(?:[\s\u00a0\u202f]\d{3})*|\d{1,16}),(\d{2})\s+(RUR|RUB|AMD|USD|EUR)$/
      .exec(text.trim());
  if (!match || (match[4] === "RUR" ? "RUB" : match[4]) !== currency) {
    throw invalid();
  }
  const amount = BigInt(match[2].replace(/\s/g, "")) * 100n + BigInt(match[3]);
  return match[1] === "-" ? -amount : amount;
}
function decimal(value: bigint): string {
  const n = value < 0n ? -value : value;
  return `${n / 100n}.${String(n % 100n).padStart(2, "0")}`;
}

export async function parseAlfaPdf(
  bytes: Uint8Array,
  accountCurrency: string,
  categories: Category[],
): Promise<ParsedImport> {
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
    const pages: Token[][] = [];
    for (let n = 1; n <= document.numPages; n++) {
      const content = await (await document.getPage(n)).getTextContent();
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
    return parseAlfaPdfText(pages, accountCurrency, categories);
  } finally {
    await document.destroy();
  }
}

export function parseAlfaPdfText(
  pages: Token[][],
  accountCurrency: string,
  categories: Category[],
): ParsedImport {
  const first = pages[0];
  if (
    !first || !["RUB", "AMD", "USD", "EUR"].includes(accountCurrency) ||
    !first.some((t) => /альфа.банк/iu.test(t.text)) ||
    !first.some((t) => /^выписка по счету$/iu.test(t.text))
  ) throw invalid();
  const summary = [
    "Входящий остаток",
    "Поступления",
    "Расходы",
    "Исходящий остаток",
  ].map((label) => {
    const labels = first.filter((t) => t.text === label);
    if (labels.length !== 1) throw invalid();
    const amounts = first.filter((t) =>
      t.x > 450 && Math.abs(t.y - labels[0].y) < 2
    );
    if (amounts.length !== 1) throw invalid();
    return money(amounts[0].text, accountCurrency);
  });
  if (summary[1] < 0n || summary[2] < 0n) throw invalid();
  const items: ImportItem[] = [];
  let incoming = 0n, outgoing = 0n;
  for (const page of pages) {
    const headers = page.filter((t) => t.x < 65 && t.text === "Дата проводки");
    if (headers.length !== 1) throw invalid();
    // The signature block is below the table, including the employee name
    // above this label. Do not attach it to the last transaction on the page.
    const signatures = page.filter((t) =>
      t.x > 300 && t.y < 150 && t.text === "Уполномоченное лицо"
    );
    if (signatures.length !== 1) throw invalid();
    const tableBottom = signatures[0].y + 15;
    const dates = page.filter((t) =>
      t.x < 65 && datePattern.test(t.text) && t.y > tableBottom &&
      t.y < headers[0].y - 5
    ).sort((a, b) => b.y - a.y);
    for (let index = 0; index < dates.length; index++) {
      const row = dates[index], nextY = dates[index + 1]?.y ?? tableBottom;
      const same = page.filter((t) => Math.abs(t.y - row.y) < 2);
      const codes = same.filter((t) => t.x >= 75 && t.x < 185);
      const amounts = same.filter((t) => t.x >= 490);
      if (
        codes.length !== 1 || !/^[A-Za-z0-9_-]{3,40}$/.test(codes[0].text) ||
        amounts.length !== 1
      ) throw invalid();
      const signed = money(amounts[0].text, accountCurrency);
      if (signed === 0n) throw invalid();
      const type = signed < 0n ? "expense" : "income";
      if (signed < 0n) outgoing -= signed;
      else incoming += signed;
      const fallback = categories.filter((c) =>
        c.kind === type &&
        c.name.trim().toLowerCase() ===
          (type === "income" ? "прочие доходы" : "прочие расходы")
      );
      if (fallback.length !== 1) {
        throw new ImportFormatError(
          "Не найдена категория по умолчанию для выписки.",
        );
      }
      const description = page.filter((t) =>
        t.x >= 180 && t.x < 490 && t.y <= row.y + 2 && t.y > nextY + 2
      )
        .sort((a, b) => b.y - a.y || a.x - b.x).map((t) => t.text).join(" ")
        .replace(/\s+/g, " ").trim();
      if (!description || description.length > 500) throw invalid();
      const transactionDate = isoDate(row.text);
      const mcc = /\bMCC\s*(\d{4})\b/i.exec(description)?.[1];
      items.push({
        row_number: items.length + 2,
        transaction_date: transactionDate,
        transaction_type: type,
        amount: decimal(signed),
        currency: accountCurrency,
        account_amount: decimal(signed),
        category_id: fallback[0].id,
        raw_description: description,
        raw_data: {
          posting_date: transactionDate,
          bank_operation_code: codes[0].text,
          ...(mcc ? { mcc } : {}),
        },
      });
      if (items.length > 500) {
        throw new ImportFormatError("Допускается не более 500 строк операций.");
      }
    }
  }
  if (
    !items.length || incoming !== summary[1] || outgoing !== summary[2] ||
    summary[0] + incoming - outgoing !== summary[3]
  ) {
    throw new ImportFormatError(
      "Операции и итоги выписки Альфа-Банка не сходятся. Импорт остановлен.",
    );
  }
  return { items, errors: [], errorCount: 0 };
}
