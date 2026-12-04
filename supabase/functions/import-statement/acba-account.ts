import { readXlsx } from "./xlsx.ts";
import {
  type Category,
  type ImportError,
  ImportFormatError,
  type ImportItem,
  type ParsedImport,
} from "./parser.ts";

export function isAcbaAccountHeader(
  rows: Map<number, Record<string, string>>,
): boolean {
  return [...rows].some(([number, row]) => {
    const before = rows.get(number - 1);
    return row.B?.trim() === "Ամսաթիվ" && row.C?.trim() === "Գումար" &&
      row.D?.trim() === "Արժույթ" &&
      row.E?.trim() === "Մուտք" && row.G?.trim() === "Ելք" &&
      /Գործարքի գումար.*աշվի արժույթով/iu.test(before?.E ?? "") &&
      before?.M?.trim() === "Գործարքի նկարագրություն";
  });
}
function money(raw: string): bigint | null {
  const s = raw.trim().replace(/[\s\u00a0\u202f]/g, "");
  if (!/^[+-]?(?:\d{1,3}(?:,\d{3})+|\d{1,18})(?:\.\d{1,2})?$/.test(s)) {
    return null;
  }
  const normalized = s.replaceAll(",", "");
  const negative = normalized.startsWith("-");
  const [whole, fraction = ""] = normalized.replace(/^[+-]/, "").split(".");
  const cents = BigInt(whole) * 100n + BigInt(fraction.padEnd(2, "0"));
  return negative ? -cents : cents;
}
function textAmount(value: bigint): string {
  const positive = value < 0n ? -value : value;
  return `${positive / 100n}.${(positive % 100n).toString().padStart(2, "0")}`;
}
function date(raw: string): string | null {
  const value = raw.trim();
  if (!/^\d{1,6}$/.test(value)) return null;
  const serial = Number(value);
  if (serial < 61 || serial > 73415) return null;
  const d = new Date(Date.UTC(1899, 11, 30) + serial * 86400000);
  return Number.isNaN(d.valueOf()) ? null : d.toISOString().slice(0, 10);
}
export async function parseAcbaAccountXlsx(
  bytes: Uint8Array,
  currency: string,
  categories: Category[],
): Promise<ParsedImport> {
  const { shared, rows } = await readXlsx(bytes);
  if (
    !shared.some((s) => /acba|ակբա/iu.test(s)) || !isAcbaAccountHeader(rows)
  ) {
    throw new ImportFormatError(
      "Формат XLSX не соответствует поддерживаемой выписке ACBA.",
    );
  }
  const headers = [...rows].filter(([num, r]) =>
    isAcbaAccountHeader(new Map([[num - 1, rows.get(num - 1) ?? {}], [num, r]]))
  );
  if (headers.length !== 1) {
    throw new ImportFormatError("В выписке найдено несколько таблиц операций.");
  }
  const header = headers[0][0];
  const summaryRows = [...rows].filter(([num, c]) =>
    num < header &&
    /ԿԱՏԱՐՎԱԾ ԳՈՐԾԱՐՔՆԵՐԻ ՎԵՐԱԲԵՐՅԱԼ ԱՄՓՈՓ ՏԵՂԵԿԱՏՎՈՒԹՅՈՒՆ/u.test(c.B ?? "")
  );
  if (summaryRows.length !== 1) {
    throw new ImportFormatError("Не найдены контрольные остатки ACBA.");
  }
  const [summaryLine, summary] = summaryRows[0];
  const statementCurrency = /\(([A-Z]{3})\s*\)/.exec(summary.B ?? "")?.[1];
  if (statementCurrency !== currency) {
    throw new ImportFormatError(
      "Валюта счёта в выписке не совпадает с валютой выбранного счёта.",
    );
  }
  const totals = rows.get(summaryLine + 2);
  const opening = money(totals?.B ?? ""),
    credits = money(totals?.D ?? ""),
    debits = money(totals?.G ?? ""),
    closing = money(totals?.Q ?? "");
  if (
    opening === null || credits === null || debits === null ||
    closing === null || credits < 0n || debits > 0n
  ) {
    throw new ImportFormatError(
      "Не удалось прочитать контрольные остатки ACBA.",
    );
  }
  const items: ImportItem[] = [], errors: ImportError[] = [];
  let errorCount = 0, count = 0, income = 0n, expense = 0n, started = false;
  const error = (row: number, message: string) => {
    errorCount++;
    if (errors.length < 100) errors.push({ row, message });
  };
  for (const [num, cell] of rows) {
    if (num <= header) continue;
    const rawDate = (cell.B ?? "").trim();
    const hasOperation =
      !!(cell.C?.trim() || cell.D?.trim() || cell.E?.trim() || cell.G?.trim());
    if (!hasOperation) {
      if (rawDate && started) break;
      continue;
    }
    started = true;
    if (++count > 500) {
      throw new ImportFormatError("Допускается не более 500 строк операций.");
    }
    const transactionDate = date(rawDate),
      original = money(cell.C ?? ""),
      inValue = money(cell.E ?? ""),
      outValue = money(cell.G ?? "");
    const incoming = inValue !== null && inValue > 0n && outValue === 0n;
    const outgoing = outValue !== null && outValue < 0n && inValue === 0n;
    const kind = incoming ? "income" : "expense";
    const accountAmount = incoming ? inValue : outgoing ? -outValue : null;
    const originalCurrency = (cell.D ?? "").trim().toUpperCase();
    const matches = categories.filter((c) =>
      c.kind === kind &&
      c.name.trim().toLocaleLowerCase("ru") ===
        (incoming ? "прочие доходы" : "прочие расходы")
    );
    const description = (cell.M ?? "").trim();
    let problem = "";
    if (!transactionDate) problem = "Не удалось определить дату операции.";
    else if (accountAmount === null) {
      problem = "Не удалось определить приход или расход по счёту.";
    } else if (
      original === null || original <= 0n ||
      !["AMD", "RUB", "USD", "EUR"].includes(originalCurrency)
    ) problem = "Некорректная сумма или валюта операции.";
    else if (originalCurrency === currency && original !== accountAmount) {
      problem = "Суммы в одинаковой валюте не совпадают.";
    } else if (matches.length !== 1) {
      problem = "Не найдена категория прочих доходов или расходов.";
    } else if (description.length > 500) {
      problem = "Описание длиннее 500 символов.";
    }
    if (problem) {
      error(num, problem);
      continue;
    }
    if (incoming) income += accountAmount!;
    else expense -= accountAmount!;
    items.push({
      row_number: num,
      transaction_date: transactionDate!,
      transaction_type: kind,
      amount: textAmount(original!),
      currency: originalCurrency,
      account_amount: textAmount(accountAmount!),
      category_id: matches[0].id,
      raw_description: description || null,
      raw_data: { ...cell },
    });
  }
  if (!count) error(header, "В выписке нет операций.");
  if (
    !errorCount &&
    (income !== credits || expense !== debits ||
      opening + income + expense !== closing)
  ) {
    error(
      summaryLine + 2,
      "Операции не совпадают с контрольными итогами и остатком выписки.",
    );
  }
  if (
    [
      ...shared,
      ...Array.from(rows.values()).flatMap((row) => Object.values(row)),
    ].some((s) =>
      /չձևակերպված|չհաստատված|չհաշվառված|pending\s+transactions/iu.test(s)
    )
  ) {
    error(
      header,
      "Найдены неподтверждённые операции: этот блок пока не поддерживается.",
    );
  }
  return { items, errors, errorCount, format: "acba_account_xlsx_v1" };
}
