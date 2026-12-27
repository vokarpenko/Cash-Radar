import {
  type Category,
  type ImportError,
  ImportFormatError,
  type ImportItem,
  type ParsedImport,
  parseRows,
  raiffeisenHeader,
} from "./parser.ts";

function date(input: string, withTime = false): string | null {
  const match = /^(\d{2})\.(\d{2})\.(\d{4})(?: (\d{2}):(\d{2}))?$/.exec(
    input.trim(),
  );
  if (!match || (withTime && !match[4]) || (!withTime && match[4])) return null;
  if (match[4] && (Number(match[4]) > 23 || Number(match[5]) > 59)) return null;
  const value = `${match[3]}-${match[2]}-${match[1]}`;
  const parsed = new Date(`${value}T00:00:00Z`);
  return value >= "1900-01-01" && value <= "2100-12-31" &&
      !Number.isNaN(parsed.valueOf()) &&
      parsed.toISOString().slice(0, 10) === value
    ? value
    : null;
}

function amount(input: string): string | null {
  const value = input.trim().replace(/[\s\u00a0\u202f]/g, "").replace(",", ".");
  if (!/^\d{1,18}(?:\.\d{1,2})?$/.test(value)) return null;
  const [integer, fraction = ""] = value.split(".");
  if (BigInt(integer) === 0n && (!fraction || BigInt(fraction) === 0n)) {
    return null;
  }
  return `${integer.replace(/^0+(?=\d)/, "")}.${fraction.padEnd(2, "0")}`;
}

export function parseRaiffeisenCsv(
  bytes: Uint8Array,
  accountCurrency: string,
  categories: Category[],
): ParsedImport {
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes).replace(
      /^\uFEFF/,
      "",
    );
  } catch {
    throw new ImportFormatError("Файл Райффайзенбанка должен быть в UTF-8.");
  }
  const rows = parseRows(text, ";", raiffeisenHeader.length);
  if (
    !rows.length || rows[0].values.length !== raiffeisenHeader.length ||
    rows[0].values.some((v, i) => v !== raiffeisenHeader[i])
  ) {
    throw new ImportFormatError(
      "Формат CSV не соответствует выписке Райффайзенбанка.",
    );
  }
  const items: ImportItem[] = [], errors: ImportError[] = [];
  let errorCount = 0;
  for (const row of rows.slice(1)) {
    const values = row.values;
    if (values.length !== raiffeisenHeader.length) {
      errorCount++;
      if (errors.length < 100) {
        errors.push({
          row: row.line,
          message: "Неверное количество столбцов.",
        });
      }
      continue;
    }
    const [
      operationDate,
      postingDate,
      documentNumber,
      incoming,
      outgoing,
      currency,
      accountIncoming,
      accountOutgoing,
      accountCode,
      description,
    ] = values;
    const isIncome = !!incoming?.trim() && !outgoing?.trim();
    const isExpense = !!outgoing?.trim() && !incoming?.trim();
    const type = isIncome ? "income" : "expense";
    const originalAmount = amount(isIncome ? incoming : outgoing ?? "");
    const accountAmount = amount(
      isIncome ? accountIncoming ?? "" : accountOutgoing ?? "",
    );
    const originalCurrency = currency?.trim().toUpperCase() === "RUR"
      ? "RUB"
      : currency?.trim().toUpperCase();
    const actualCurrency = accountCode?.trim().toUpperCase() === "RUR"
      ? "RUB"
      : accountCode?.trim().toUpperCase();
    const day = date(operationDate ?? "", true),
      posting = date(postingDate ?? "");
    const categoryName = isIncome ? "прочие доходы" : "прочие расходы";
    const matching = categories.filter((c) =>
      c.kind === type && c.name.trim().toLocaleLowerCase("ru") === categoryName
    );
    let error = "";
    if (!day || !posting) {
      error = "Не удалось определить дату операции или проводки.";
    } else if (!isIncome && !isExpense) {
      error = "Не удалось определить направление операции.";
    } else if (
      !originalAmount || !accountAmount ||
      (isIncome ? !!accountOutgoing.trim() : !!accountIncoming.trim())
    ) error = "Не удалось определить суммы операции и счёта.";
    else if (
      !["AMD", "RUB", "USD", "EUR"].includes(originalCurrency ?? "") ||
      actualCurrency !== accountCurrency
    ) {
      error =
        "Валюта выписки не совпадает с валютой счёта или не поддерживается.";
    } else if (
      originalCurrency === actualCurrency && originalAmount !== accountAmount
    ) error = "Суммы в одинаковой валюте не совпадают.";
    else if (
      !description?.trim() || description.trim().length > 500 ||
      (documentNumber?.length ?? 0) > 160
    ) error = "Не удалось прочитать описание операции.";
    else if (matching.length !== 1) {
      error = "Не найдена однозначная категория по умолчанию.";
    }
    if (error) {
      errorCount++;
      if (errors.length < 100) errors.push({ row: row.line, message: error });
      continue;
    }
    items.push({
      row_number: row.line,
      transaction_date: day!,
      transaction_type: type,
      amount: originalAmount!,
      currency: originalCurrency!,
      account_amount: accountAmount!,
      category_id: matching[0].id,
      raw_description: description.trim(),
      raw_data: {
        operation_time: operationDate.trim().slice(-5),
        posting_date: posting!,
        bank_operation_code: documentNumber.trim(),
      },
    });
  }
  if (rows.length === 1) {
    errorCount++;
    errors.push({ row: 1, message: "В файле нет операций." });
  }
  return { items, errors, errorCount };
}
