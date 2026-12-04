// This fixture uses only a synthetic test password and synthetic transactions.
import { Buffer } from "node:buffer";
import office from "npm:officecrypto-tool@0.0.19";
const folder = new URL("./", import.meta.url);
for (
  const [source, target] of [
    ["acba_synthetic.xlsx", "acba_encrypted_synthetic.xlsx"],
    ["acba_account_synthetic.xlsx", "acba_account_encrypted_synthetic.xlsx"],
  ]
) {
  const plain = await Deno.readFile(new URL(source, folder));
  const encrypted = office.encrypt(Buffer.from(plain), {
    password: "synthetic-only",
    type: "standard",
  });
  await Deno.writeFile(new URL(target, folder), encrypted);
}
