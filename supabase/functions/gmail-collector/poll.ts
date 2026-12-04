import type { AttachmentRef, Message } from "./gmail.ts";
import { GmailError } from "./gmail.ts";
export type Route = {
  labelId: string;
  accountId: string;
  bankCode: "ameria_am" | "alfa_ru" | "acba_am";
};
export interface Mailbox {
  list(
    label: string,
    page?: string,
  ): Promise<{ ids: string[]; nextPageToken?: string }>;
  message(id: string): Promise<Message>;
  attachment(id: string, ref: AttachmentRef): Promise<Uint8Array>;
  mark(id: string, done: string, source: string): Promise<void>;
}
export interface Store {
  cursor(label: string): Promise<string | undefined>;
  setCursor(label: string, cursor?: string): Promise<void>;
  claim(
    route: Route,
    message: string,
    ref: AttachmentRef,
    lease: string,
  ): Promise<"claimed" | "complete" | "busy" | "wrong_account">;
  finish(
    message: string,
    ref: AttachmentRef,
    lease: string,
    batch: string | null,
    error: string | null,
  ): Promise<boolean>;
  prepare(
    route: Route,
    bytes: Uint8Array,
    filename: string,
  ): Promise<{ batch: string }>;
  resolveAttachment?(route: Route, bytes: Uint8Array): Promise<Route | null>;
  autoAlfa?(
    route: Route,
    message: string,
    ref: AttachmentRef,
    lease: string,
    batch: string,
  ): Promise<void>;
}
export type Stats = {
  scanned: number;
  prepared: number;
  failed: number;
  marked: number;
  errorCode?: string;
};
export async function poll(
  mail: Mailbox,
  store: Store,
  routes: Route[],
  done: string,
  now: () => number = Date.now,
): Promise<Stats> {
  const started = now(),
    stats: Stats = { scanned: 0, prepared: 0, failed: 0, marked: 0 };
  const allowed = [
    "authorization_expired",
    "rate_limited",
    "provider_unavailable",
    "unsupported_attachment",
    "unsupported_encrypted",
    "acba_password_missing",
    "acba_password_invalid",
    "ameria_format_unsupported",
    "acba_format_unsupported",
    "statement_currency_mismatch",
    "encryption_unsupported",
    "wrong_account",
    "account_unavailable",
    "statement_account_unmapped",
    "statement_account_ambiguous",
    "invalid_attachment",
    "invalid_attachment_size",
    "message_too_complex",
    "auto_review_duplicates",
    "auto_not_ready",
    "auto_ai_pending",
    "auto_ai_unavailable",
  ];
  function failure(e?: unknown): string {
    stats.failed++;
    const code = e instanceof GmailError && allowed.includes(e.code)
      ? e.code
      : "import_failed";
    stats.errorCode ??= code;
    return code;
  }
  for (const route of routes) {
    if (now() - started >= 85_000) break;
    const cursor = await store.cursor(route.labelId);
    let page;
    try {
      page = await mail.list(route.labelId, cursor);
    } catch (e) {
      if (cursor && e instanceof GmailError && e.status === 400) {
        await store.setCursor(route.labelId);
        failure();
        continue;
      }
      throw e;
    }
    let pageFinished = true;
    for (const id of page.ids) {
      if (now() - started >= 85_000) {
        pageFinished = false;
        break;
      }
      stats.scanned++;
      let msg: Message;
      try {
        msg = await mail.message(id);
      } catch (e) {
        failure(e);
        continue;
      }
      if (!msg.attachments.length) {
        failure(new GmailError("unsupported_attachment"));
        continue;
      }
      let allComplete = true;
      for (const ref of msg.attachments) {
        if (now() - started >= 85_000) {
          allComplete = false;
          pageFinished = false;
          break;
        }
        let target = route;
        let bytes: Uint8Array | undefined;
        if (route.bankCode === "ameria_am" && store.resolveAttachment) {
          try {
            bytes = await mail.attachment(id, ref);
            const resolved = await store.resolveAttachment(route, bytes);
            if (!resolved) continue;
            target = resolved;
          } catch (e) {
            allComplete = false;
            const code = failure(e);
            // Record the filename and error even before an account can be
            // resolved. This claim cannot create an import or move a completed job.
            try {
              const lease = crypto.randomUUID();
              if (await store.claim(route, id, ref, lease) === "claimed") {
                await store.finish(id, ref, lease, null, code);
              }
            } catch {
              // The run-level error still keeps the message unprocessed.
            }
            continue;
          }
        }
        const lease = crypto.randomUUID();
        const claim = await store.claim(target, id, ref, lease);
        if (claim === "complete") continue;
        if (claim !== "claimed") {
          allComplete = false;
          failure(
            claim === "wrong_account"
              ? new GmailError("wrong_account")
              : undefined,
          );
          continue;
        }
        try {
          bytes ??= await mail.attachment(id, ref);
          const prepared = await store.prepare(target, bytes, ref.filename);
          if (route.bankCode === "alfa_ru" && store.autoAlfa) {
            await store.autoAlfa(route, id, ref, lease, prepared.batch);
          }
          if (!await store.finish(id, ref, lease, prepared.batch, null)) {
            allComplete = false;
            failure();
          } else stats.prepared++;
        } catch (e) {
          allComplete = false;
          const code = failure(e);
          await store.finish(id, ref, lease, null, code);
        }
      }
      if (allComplete) {
        try {
          await mail.mark(id, done, route.labelId);
          stats.marked++;
        } catch (e) {
          failure(e);
        }
      }
      if (!pageFinished) break;
    }
    if (pageFinished) await store.setCursor(route.labelId, page.nextPageToken);
  }
  return stats;
}
