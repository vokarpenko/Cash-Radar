import { readXlsx } from "../import-statement/xlsx.ts";
import { parseAmeriaXlsx } from "../import-statement/ameria.ts";
import { GmailError } from "./gmail.ts";

export type AmeriaStatement = {
  kind: "bank" | "card";
  last4: string;
  currency: string;
  empty: boolean;
};

// Read only identity fields from the sheet; neither raw content nor full numbers leave this function.
export async function inspectAmeria(
  bytes: Uint8Array,
): Promise<AmeriaStatement> {
  try {
    const { rows } = await readXlsx(bytes);
    let kind: "bank" | "card" | undefined;
    for (const [num, cells] of rows) {
      const prior = rows.get(num - 1);
      if (
        cells.A?.trim() !== "Date" || cells.B?.trim() !== "Amount" ||
        cells.C?.trim() !== "Currency"
      ) continue;
      const found = prior?.E?.trim() === "Amount in account currency" &&
          cells.E?.trim() === "Credit" && cells.G?.trim() === "Debit"
        ? "bank"
        : prior?.D?.trim() === "Amount in card currency" &&
            cells.D?.trim() === "Credit" && cells.F?.trim() === "Debit"
        ? "card"
        : undefined;
      if (found) {
        if (kind) throw new Error();
        kind = found;
      }
    }
    if (!kind) throw new Error();
    let currency: string | undefined, identity: string | undefined;
    for (const cells of rows.values()) {
      if ((kind === "bank" ? cells.P : cells.O)?.trim() === "Currency") {
        currency = (kind === "bank" ? cells.R : cells.Q)?.trim().toUpperCase();
      }
      if (kind === "bank" && cells.P?.trim() === "Account #") {
        identity = cells.R;
      }
      if (kind === "card" && /^Card number$/i.test(cells.O?.trim() ?? "")) {
        identity = cells.R;
      }
    }
    if (!currency || !["AMD", "RUB", "USD", "EUR"].includes(currency)) {
      throw new Error();
    }
    const parsed = await parseAmeriaXlsx(bytes, currency, [
      { id: "income", name: "Прочие доходы", kind: "income" },
      { id: "expense", name: "Прочие расходы", kind: "expense" },
      {
        id: "own-in",
        name: "Перевод собственных средств",
        kind: "income",
        is_internal_transfer: true,
      },
      {
        id: "own-out",
        name: "Перевод собственных средств",
        kind: "expense",
        is_internal_transfer: true,
      },
    ]);
    const empty = parsed.items.length === 0 && parsed.errorCount === 1 &&
      parsed.errors[0]?.message === "В выписке нет операций.";
    // Empty statements are skipped only after the existing parser validates their structure.
    if (empty) return { kind, currency, last4: "", empty: true };
    const normalized = (identity ?? "").replace(/[\s-]/g, "");
    if (!/^(?:\d{16}|[xX*•]+\d{4})$/.test(normalized)) throw new Error();
    return { kind, currency, last4: normalized.slice(-4), empty: false };
  } catch (e) {
    if (e instanceof GmailError) throw e;
    throw new GmailError("ameria_format_unsupported");
  }
}
