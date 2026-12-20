import {
  splitPhrase,
  translatePhrase,
  validPhrases,
} from "../functions/translate-armenian/core.ts";
function assertEquals(actual: unknown, expected: unknown) {
  if (actual !== expected) {
    throw new Error(`Expected ${expected}, got ${actual}`);
  }
}

Deno.test("accepts only bounded distinct Armenian fragments", () => {
  assertEquals(validPhrases(["Փոխանցում հաշվին", "Վճարում"]), true);
  assertEquals(validPhrases(["Վճարում 123"]), false);
  assertEquals(validPhrases(["Վճարում EN"]), false);
  assertEquals(validPhrases(["Վճարում", "Վճարում"]), false);
  assertEquals(validPhrases([]), false);
  assertEquals(validPhrases(["ա".repeat(501)]), false);
});

Deno.test("splits long Armenian fragments at UTF-8 byte limits without losing text", () => {
  for (
    const phrase of ["ա".repeat(500), `${"ա".repeat(200)}  ${"բ".repeat(200)}`]
  ) {
    const pieces = splitPhrase(phrase);
    assertEquals(pieces.join(""), phrase);
    assertEquals(
      pieces.every((s) => new TextEncoder().encode(s).length <= 500),
      true,
    );
  }
});

Deno.test("sends Armenian and contact email to MyMemory and returns the translation", async () => {
  const fakeFetch: typeof fetch = (input) => {
    const url = new URL(String(input));
    assertEquals(url.searchParams.get("q"), "Վճարում");
    assertEquals(url.searchParams.get("langpair"), "hy|en");
    assertEquals(url.searchParams.get("de"), "test@example.com");
    return Promise.resolve(
      Response.json({
        responseStatus: 200,
        quotaFinished: false,
        responseData: { translatedText: "Payment" },
      }),
    );
  };
  assertEquals(
    await translatePhrase("Վճարում", "test@example.com", "en", fakeFetch),
    "Payment",
  );
});

Deno.test("rejects provider quota messages and unsuccessful responses even with HTTP 200", async () => {
  for (
    const data of [
      {
        responseStatus: 429,
        responseData: { translatedText: "Limit reached" },
      },
      {
        responseStatus: 200,
        quotaFinished: true,
        responseData: { translatedText: "Limit reached" },
      },
      {
        responseStatus: 200,
        responseData: { translatedText: "MYMEMORY WARNING: LIMIT REACHED" },
      },
    ]
  ) {
    let rejected = false;
    try {
      await translatePhrase(
        "Վճարում",
        "test@example.com",
        "en",
        () => Promise.resolve(Response.json(data)),
      );
    } catch {
      rejected = true;
    }
    assertEquals(rejected, true);
  }
});

Deno.test("requests Russian when selected", async () => {
  const fakeFetch: typeof fetch = (input) => {
    assertEquals(new URL(String(input)).searchParams.get("langpair"), "hy|ru");
    return Promise.resolve(
      Response.json({
        responseStatus: 200,
        responseData: { translatedText: "Оплата" },
      }),
    );
  };
  assertEquals(
    await translatePhrase("Վճարում", "test@example.com", "ru", fakeFetch),
    "Оплата",
  );
});
