import { inspectAmeria } from "../functions/gmail-collector/ameria-routing.ts";
import { GmailError } from "../functions/gmail-collector/gmail.ts";
function check(ok: unknown, message = "assertion failed"): asserts ok {
  if (!ok) throw new Error(message);
}
async function sample(name: string): Promise<Uint8Array> {
  return await Deno.readFile(new URL(`./fixtures/${name}`, import.meta.url));
}
Deno.test("Ameria routing reads the account and card identifiers and detects validated empty statements", async () => {
  const account = await inspectAmeria(
    await sample("ameria_account_routing_synthetic.xlsx"),
  );
  const card = await inspectAmeria(
    await sample("ameria_card_routing_synthetic.xlsx"),
  );
  const empty = await inspectAmeria(
    await sample("ameria_empty_routing_synthetic.xlsx"),
  );
  check(account.kind === "bank" && account.last4 === "9100" && !account.empty);
  check(card.kind === "card" && card.last4 === "0141" && !card.empty);
  check(empty.kind === "bank" && empty.empty);
});
Deno.test("Ameria routing does not treat invalid or unknown files as empty", async () => {
  let caught: unknown;
  try {
    await inspectAmeria(new Uint8Array([1, 2, 3]));
  } catch (e) {
    caught = e;
  }
  check(
    caught instanceof GmailError && caught.code === "ameria_format_unsupported",
  );
});
