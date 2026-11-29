import { Database } from "../functions/gmail-collector/database.ts";
import type { Route } from "../functions/gmail-collector/poll.ts";
import type { AttachmentRef } from "../functions/gmail-collector/gmail.ts";

const route: Route = {
  labelId: "Label_1",
  accountId: "account",
  bankCode: "alfa_ru",
};
const ref: AttachmentRef = {
  partId: "0",
  attachmentId: "ephemeral",
  filename: "test.xlsx",
  size: 1,
};

Deno.test("Alfa collector checks the lease and confirms only after categorization", async () => {
  const original = globalThis.fetch;
  const calls: string[] = [];
  globalThis.fetch = ((input: string | URL | Request, init?: RequestInit) => {
    const name = String(input).split("/").pop()!;
    const body = JSON.parse(String(init?.body));
    calls.push(name + (body.p_confirm ? ":confirm" : ""));
    if (
      name === "gmail_alfa_check" &&
      (body.p_attachment !== "part_0" || body.p_lease !== "lease")
    ) {
      throw Error("Collector did not bind the lease and stable attachment key");
    }
    const result = name === "gmail_alfa_ai_candidates"
      ? []
      : body.p_confirm
      ? "completed"
      : "ready";
    return Promise.resolve(new Response(JSON.stringify(result)));
  }) as typeof fetch;
  try {
    const db = new Database("http://localhost", "key", "user", undefined, true);
    await db.autoAlfa(route, "message", ref, "lease", "batch");
    if (
      calls.join(",") !==
        "gmail_alfa_check,gmail_alfa_ai_candidates,gmail_alfa_check:confirm"
    ) {
      throw Error("Unexpected automatic import sequence");
    }
  } finally {
    globalThis.fetch = original;
  }
});

Deno.test("Alfa collector stops at possible duplicates", async () => {
  const original = globalThis.fetch;
  let calls = 0;
  globalThis.fetch = (() => {
    calls++;
    return Promise.resolve(new Response(JSON.stringify("review_duplicates")));
  }) as typeof fetch;
  try {
    const db = new Database("http://localhost", "key", "user", undefined, true);
    try {
      await db.autoAlfa(route, "message", ref, "lease", "batch");
      throw Error("Duplicate was accepted");
    } catch (error) {
      if (
        !(error instanceof Error) || !("code" in error) ||
        error.code !== "auto_review_duplicates"
      ) throw error;
    }
    if (calls !== 1) throw Error("Unexpected calls after duplicate check");
  } finally {
    globalThis.fetch = original;
  }
});
