export const armenianPhrase =
  /^[\u0531-\u0556\u0559-\u055f\u0560-\u0588]+(?:[ \t]+[\u0531-\u0556\u0559-\u055f\u0560-\u0588]+)*$/u;
const encoder = new TextEncoder();
export function validPhrases(value: unknown): value is string[] {
  return Array.isArray(value) && value.length > 0 && value.length <= 10 &&
    value.every((s) =>
      typeof s === "string" && s.length <= 500 && armenianPhrase.test(s)
    ) &&
    new Set(value).size === value.length;
}

// MyMemory limits q to 500 UTF-8 bytes, not 500 Unicode characters.
export function splitPhrase(phrase: string): string[] {
  const pieces: string[] = [];
  let rest = phrase;
  while (encoder.encode(rest).length > 500) {
    let end = 0, bytes = 0, whitespace = -1;
    for (const char of rest) {
      const length = encoder.encode(char).length;
      if (bytes + length > 500) break;
      if (char === " " || char === "\t") whitespace = end;
      bytes += length;
      end += char.length;
    }
    if (whitespace > 0) end = whitespace;
    pieces.push(rest.slice(0, end));
    rest = rest.slice(end);
    const separator = rest.match(/^[ \t]+/)?.[0];
    if (separator) {
      pieces.push(separator);
      rest = rest.slice(separator.length);
    }
  }
  if (rest) pieces.push(rest);
  return pieces;
}

export async function translatePhrase(
  phrase: string,
  email: string,
  target: "en" | "ru" = "en",
  request: typeof fetch = fetch,
): Promise<string> {
  let translated = "";
  for (const piece of splitPhrase(phrase)) {
    if (/^[ \t]+$/.test(piece)) {
      translated += piece;
      continue;
    }
    const params = new URLSearchParams({
      q: piece,
      langpair: `hy|${target}`,
      de: email,
    });
    const result = await request(
      `https://api.mymemory.translated.net/get?${params}`,
      {
        signal: AbortSignal.timeout(10000),
      },
    );
    if (!result.ok) throw new Error("Translation unavailable");
    const data = await result.json();
    const text = data?.responseData?.translatedText;
    if (
      Number(data?.responseStatus) !== 200 || data?.quotaFinished === true ||
      typeof text !== "string" || !text.trim() || text.length > 2000 ||
      /^MYMEMORY WARNING:/i.test(text)
    ) {
      throw new Error("Invalid translation");
    }
    translated += text;
  }
  return translated;
}
