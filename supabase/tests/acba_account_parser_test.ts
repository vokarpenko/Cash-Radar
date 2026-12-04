import { parseAcbaAccountXlsx } from "../functions/import-statement/acba-account.ts";
const categories = [
  { id: "expense", name: "Прочие расходы", kind: "expense" },
  { id: "income", name: "Прочие доходы", kind: "income" },
];
function assert(ok: unknown, text = "assertion failed"): asserts ok {
  if (!ok) throw Error(text);
}
const sample = async (name: string) =>
  await Deno.readFile(new URL(`./fixtures/${name}`, import.meta.url));
Deno.test("ACBA account parses income and expense and reconciles statement totals", async () => {
  const parsed = await parseAcbaAccountXlsx(
    await sample("acba_account_synthetic.xlsx"),
    "AMD",
    categories,
  );
  assert(
    parsed.format === "acba_account_xlsx_v1" && parsed.errorCount === 0 &&
      parsed.items.length === 2,
  );
  assert(
    parsed.items[0].transaction_type === "income" &&
      parsed.items[0].amount === "100.00",
  );
  assert(
    parsed.items[1].transaction_type === "expense" &&
      parsed.items[1].amount === "50.00",
  );
  assert(parsed.items[0].transaction_date === "2026-10-01");
});
Deno.test("ACBA account blocks a wrong closing balance and malformed transaction dates", async () => {
  const unbalanced = await parseAcbaAccountXlsx(
    await sample("acba_account_unbalanced_synthetic.xlsx"),
    "AMD",
    categories,
  );
  const invalid = await parseAcbaAccountXlsx(
    await sample("acba_account_bad_date_synthetic.xlsx"),
    "AMD",
    categories,
  );
  assert(
    unbalanced.errorCount > 0 &&
      unbalanced.errors.some((e) => e.message.includes("контрольными итогами")),
  );
  assert(
    invalid.errorCount > 0 &&
      invalid.errors.some((e) => e.message.includes("дату")),
  );
});
Deno.test("ACBA account rejects mismatched currency and unrelated card statements", async () => {
  let rejected = 0;
  for (
    const [name, currency] of [["acba_account_synthetic.xlsx", "USD"], [
      "acba_synthetic.xlsx",
      "AMD",
    ]]
  ) {
    try {
      await parseAcbaAccountXlsx(await sample(name), currency, categories);
    } catch {
      rejected++;
    }
  }
  assert(rejected === 2);
});
