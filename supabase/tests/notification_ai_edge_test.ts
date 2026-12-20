// Exercise the real Edge handler with synthetic responses, without network access.
let handler: (request: Request) => Promise<Response>;
const originalServe = Deno.serve;
const originalFetch = globalThis.fetch;
const names = [
  "SUPABASE_URL",
  "SUPABASE_ANON_KEY",
  "SUPABASE_SERVICE_ROLE_KEY",
  "GEMINI_API_KEY",
];
const previous = names.map((name) => Deno.env.get(name));
for (const name of names) {
  Deno.env.set(
    name,
    name === "SUPABASE_URL" ? "http://local.test" : "synthetic",
  );
}
Object.defineProperty(Deno, "serve", {
  configurable: true,
  value: (fn: typeof handler) => {
    handler = fn;
  },
});
await import("../functions/categorize-merchant/index.ts");
Object.defineProperty(Deno, "serve", {
  configurable: true,
  value: originalServe,
});

Deno.test("notification handler sends only server-selected names and stores validated result", async () => {
  const calls: Array<{ url: string; body: string }> = [];
  globalThis.fetch =
    (async (input: string | URL | Request, init?: RequestInit) => {
      const url = String(input), body = String(init?.body ?? "");
      calls.push({ url, body });
      if (url.endsWith("/auth/v1/user")) {
        return Response.json({ id: "af000000-0000-4000-8000-000000000001" });
      }
      if (url.endsWith("/ai_reserve")) return Response.json(true);
      if (url.endsWith("/ai_notification_candidates")) {
        return Response.json([{
          group_id: "0123456789abcdef0123456789abcdef",
          merchant: "SYNTHETICSHOP",
          kind: "expense",
          item_count: 2,
        }]);
      }
      if (url.endsWith("/ai_claim_model")) return Response.json(0);
      if (url.includes("generativelanguage.googleapis.com")) {
        return Response.json({
          candidates: [{
            finishReason: "STOP",
            content: {
              parts: [{
                text: JSON.stringify([{
                  id: "1",
                  category: "groceries",
                  confidence: 0.99,
                  unambiguous: true,
                  reason: "clear",
                }]),
              }],
            },
          }],
        });
      }
      if (url.endsWith("/ai_store_notification_results")) {
        return Response.json({
          rules: 1,
          suggestions: 0,
          unrecognized: 0,
          missing_categories: 0,
        });
      }
      if (url.endsWith("/ai_release")) return Response.json(null);
      throw Error("Unexpected request");
    }) as typeof fetch;
  try {
    const response = await handler(
      new Request("http://local.test", {
        method: "POST",
        headers: { authorization: "Bearer synthetic" },
        body: JSON.stringify({
          notification_auto: true,
          merchant: "INJECTED",
          amount: "123.45",
        }),
      }),
    );
    if (response.status !== 200 || (await response.json()).rules !== 1) {
      throw Error("Handler failed");
    }
    const gemini = calls.find((call) =>
      call.url.includes("generativelanguage.googleapis.com")
    );
    if (
      !gemini || !gemini.body.includes("SYNTHETICSHOP") ||
      gemini.body.includes("INJECTED") || gemini.body.includes("123.45") ||
      gemini.body.includes("0123456789abcdef")
    ) throw Error("Unexpected data sent");
    if (
      !calls.some((call) => call.url.endsWith("/ai_store_notification_results"))
    ) throw Error("Result not stored");
    if (!calls.some((call) => call.url.endsWith("/ai_release"))) {
      throw Error("Reservation not released");
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test("quota exhaustion releases the reservation without storing a result", async () => {
  let released = false, saved = false;
  globalThis.fetch = (async (input: string | URL | Request) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: "af000000-0000-4000-8000-000000000001" });
    }
    if (url.endsWith("/ai_reserve")) return Response.json(true);
    if (url.endsWith("/ai_notification_candidates")) {
      return Response.json([{
        group_id: "0123456789abcdef0123456789abcdef",
        merchant: "SYNTHETICSHOP",
        kind: "expense",
      }]);
    }
    if (url.endsWith("/ai_claim_model")) return Response.json(-1);
    if (url.endsWith("/ai_release")) {
      released = true;
      return Response.json(null);
    }
    if (url.endsWith("/ai_store_notification_results")) {
      saved = true;
      return Response.json({});
    }
    throw Error("Unexpected request");
  }) as typeof fetch;
  try {
    const response = await handler(
      new Request("http://local.test", {
        method: "POST",
        headers: { authorization: "Bearer synthetic" },
        body: '{"notification_auto":true}',
      }),
    );
    if (response.status !== 503 || !released || saved) {
      throw Error("Quota failure was not handled safely");
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

Deno.test("notification handler makes no model request when no candidates exist", async () => {
  let modelRequests = 0;
  globalThis.fetch = (async (input: string | URL | Request) => {
    const url = String(input);
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: "af000000-0000-4000-8000-000000000001" });
    }
    if (url.endsWith("/ai_reserve")) return Response.json(true);
    if (url.endsWith("/ai_notification_candidates")) return Response.json([]);
    if (url.endsWith("/ai_release")) return Response.json(null);
    modelRequests++;
    throw Error("Unexpected request");
  }) as typeof fetch;
  try {
    const response = await handler(
      new Request("http://local.test", {
        method: "POST",
        headers: { authorization: "Bearer synthetic" },
        body: '{"notification_auto":true}',
      }),
    );
    if (response.status !== 200 || modelRequests !== 0) {
      throw Error("Empty candidates contacted model");
    }
  } finally {
    globalThis.fetch = originalFetch;
    names.forEach((name, index) =>
      previous[index] === undefined
        ? Deno.env.delete(name)
        : Deno.env.set(name, previous[index]!)
    );
  }
});
