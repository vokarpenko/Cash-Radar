import { translatePhrase, validPhrases } from "./core.ts";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
  "Content-Type": "application/json; charset=utf-8",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers });
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers });
  }
  if (req.method !== "POST") {
    return reply({ error: "Метод не поддерживается." }, 405);
  }
  const url = Deno.env.get("SUPABASE_URL"),
    anon = Deno.env.get("SUPABASE_ANON_KEY"),
    service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const email = Deno.env.get("MYMEMORY_EMAIL")?.trim() ||
    "cash.radar.app@gmail.com";
  if (!url || !anon || !service) {
    return reply({ error: "Перевод не настроен." }, 503);
  }
  try {
    const authorization = req.headers.get("authorization") ?? "";
    if (!/^Bearer [A-Za-z0-9_.-]+$/.test(authorization)) {
      return reply({ error: "Войдите в аккаунт." }, 401);
    }
    const auth = await fetch(`${url}/auth/v1/user`, {
      headers: { apikey: anon, Authorization: authorization },
    });
    if (!auth.ok) return reply({ error: "Войдите в аккаунт." }, 401);
    const user = await auth.json();
    if (typeof user.id !== "string" || !/^[0-9a-f-]{36}$/i.test(user.id)) {
      return reply({ error: "Войдите в аккаунт." }, 401);
    }
    if (Number(req.headers.get("content-length") ?? 0) > 32000 || !req.body) {
      return reply({ error: "Некорректный запрос." }, 400);
    }
    const reader = req.body.getReader();
    const chunks: Uint8Array[] = [];
    let size = 0;
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.length;
      if (size > 32000) {
        await reader.cancel();
        return reply({ error: "Некорректный запрос." }, 400);
      }
      chunks.push(part.value);
    }
    const bytes = new Uint8Array(size);
    let offset = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, offset);
      offset += chunk.length;
    }
    const body = JSON.parse(
      new TextDecoder("utf-8", { fatal: true }).decode(bytes),
    );
    if (!validPhrases(body?.phrases)) {
      return reply({ error: "Некорректные фразы." }, 400);
    }
    const target = body.target_language ?? "en";
    if (target !== "en" && target !== "ru") {
      return reply({ error: "Язык перевода не поддерживается." }, 400);
    }
    const phrases: string[] = body.phrases;
    const serviceHeaders = {
      apikey: service,
      Authorization: `Bearer ${service}`,
      "Content-Type": "application/json",
    };
    // Process a small group concurrently. Successful results are saved even if
    // another phrase hits a provider quota or times out.
    const results = await Promise.allSettled(
      phrases.map((phrase) => translatePhrase(phrase, email, target)),
    );
    const rows = results.flatMap((result, i) =>
      result.status === "fulfilled"
        ? [{ user_id: user.id, original: phrases[i], translated: result.value }]
        : []
    );
    if (rows.length) {
      const saved = await fetch(
        `${url}/rest/v1/${
          target === "ru"
            ? "armenian_translation_cache_ru"
            : "armenian_translation_cache"
        }?on_conflict=user_id,original`,
        {
          method: "POST",
          headers: { ...serviceHeaders, Prefer: "resolution=merge-duplicates" },
          body: JSON.stringify(rows),
        },
      );
      if (!saved.ok) {
        return reply({ error: "Не удалось сохранить перевод." }, 503);
      }
    }
    return reply({
      translations: rows.map(({ original, translated }) => ({
        original,
        translated,
      })),
      incomplete: rows.length !== phrases.length,
      target_language: target,
    });
  } catch {
    return reply({ error: "Не удалось перевести операции." }, 503);
  }
});
