import { attachmentKey, GmailError } from "./gmail.ts";
import type { AttachmentRef } from "./gmail.ts";
import type { Route, Store } from "./poll.ts";
import { handleImport } from "../import-statement/handler.ts";
import { inspectAmeria } from "./ameria-routing.ts";
import {
  type Group,
  MAX_GROUPS,
  queryGemini,
} from "../categorize-merchant/core.ts";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export class Database implements Store {
  constructor(
    private base: string,
    private key: string,
    private user: string,
    private acbaPassword?: string,
    private autoAlfaEnabled = false,
    private geminiKey?: string,
  ) {}
  private async request(
    path: string,
    init: RequestInit = {},
  ): Promise<unknown> {
    const res = await fetch(this.base + "/rest/v1/" + path, {
      ...init,
      headers: {
        apikey: this.key,
        Authorization: `Bearer ${this.key}`,
        "content-type": "application/json",
        ...init.headers,
      },
      signal: AbortSignal.timeout(15_000),
    });
    if (!res.ok) throw new GmailError("database_unavailable");
    try {
      const body = await res.text();
      return body ? JSON.parse(body) : null;
    } catch {
      throw new GmailError("database_unavailable");
    }
  }
  async record(
    scanned: number,
    prepared: number,
    failed: number,
    error: string | null,
  ): Promise<void> {
    await this.request("gmail_collector_runs", {
      method: "POST",
      headers: { Prefer: "return=minimal" },
      body: JSON.stringify({
        user_id: this.user,
        scanned,
        prepared,
        failed,
        error_code: error,
      }),
    });
  }
  async checkRoute(r: Route): Promise<void> {
    const q = new URLSearchParams({
      select: "id,bank_id,is_active",
      id: `eq.${r.accountId}`,
      user_id: `eq.${this.user}`,
      limit: "1",
    });
    const rows = await this.request("accounts?" + q);
    if (
      !Array.isArray(rows) || rows.length !== 1 || !rows[0].is_active ||
      !rows[0].bank_id
    ) throw new GmailError("account_unavailable");
    const b = new URLSearchParams({
      select: "code",
      id: `eq.${rows[0].bank_id}`,
      limit: "1",
    });
    const banks = await this.request("banks?" + b);
    if (
      !Array.isArray(banks) || banks.length !== 1 ||
      banks[0].code !== r.bankCode
    ) throw new GmailError("account_unavailable");
  }
  async resolveAttachment(
    route: Route,
    bytes: Uint8Array,
  ): Promise<Route | null> {
    if (route.bankCode !== "ameria_am") return route;
    const statement = await inspectAmeria(bytes);
    if (statement.empty) return null;
    const base = new URLSearchParams({
      select: "bank_id",
      id: `eq.${route.accountId}`,
      user_id: `eq.${this.user}`,
      is_active: "eq.true",
      limit: "1",
    });
    const source = await this.request("accounts?" + base);
    if (!Array.isArray(source) || source.length !== 1 || !source[0].bank_id) {
      throw new GmailError("account_unavailable");
    }
    const query = new URLSearchParams({
      select: "id",
      user_id: `eq.${this.user}`,
      bank_id: `eq.${source[0].bank_id}`,
      is_active: "eq.true",
      account_type: `eq.${statement.kind}`,
      currency: `eq.${statement.currency}`,
      statement_last4: `eq.${statement.last4}`,
      limit: "2",
    });
    const accounts = await this.request("accounts?" + query);
    if (!Array.isArray(accounts)) throw new GmailError("database_unavailable");
    if (accounts.length !== 1) {
      throw new GmailError(
        accounts.length
          ? "statement_account_ambiguous"
          : "statement_account_unmapped",
      );
    }
    return { ...route, accountId: accounts[0].id };
  }
  async cursor(labelId: string): Promise<string | undefined> {
    const q = new URLSearchParams({
      select: "page_token",
      user_id: `eq.${this.user}`,
      label_id: `eq.${labelId}`,
      limit: "1",
    });
    const data = await this.request("gmail_poll_cursors?" + q);
    if (!Array.isArray(data) || data.length > 1) {
      throw new GmailError("database_unavailable");
    }
    return data[0]?.page_token ?? undefined;
  }
  async setCursor(labelId: string, cursor?: string): Promise<void> {
    await this.request("gmail_poll_cursors?on_conflict=user_id,label_id", {
      method: "POST",
      headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
      body: JSON.stringify({
        user_id: this.user,
        label_id: labelId,
        page_token: cursor ?? null,
        updated_at: new Date().toISOString(),
      }),
    });
  }
  async claim(
    route: Route,
    message: string,
    ref: AttachmentRef,
    lease: string,
  ): Promise<"claimed" | "complete" | "busy" | "wrong_account"> {
    const data = await this.request("rpc/gmail_claim_attachment_named", {
      method: "POST",
      body: JSON.stringify({
        p_user: this.user,
        p_account: route.accountId,
        p_message: message,
        p_attachment: attachmentKey(ref),
        p_lease: lease,
        p_filename: ref.filename,
      }),
    });
    if (
      data !== "claimed" && data !== "complete" && data !== "busy" &&
      data !== "wrong_account"
    ) throw new GmailError("database_unavailable");
    return data;
  }
  async finish(
    message: string,
    ref: AttachmentRef,
    lease: string,
    batch: string | null,
    error: string | null,
  ): Promise<boolean> {
    return await this.request("rpc/gmail_finish_attachment", {
      method: "POST",
      body: JSON.stringify({
        p_user: this.user,
        p_message: message,
        p_attachment: attachmentKey(ref),
        p_lease: lease,
        p_batch: batch,
        p_error: error,
      }),
    }) === true;
  }
  async autoAlfa(
    route: Route,
    message: string,
    ref: AttachmentRef,
    lease: string,
    batch: string,
  ): Promise<void> {
    if (!this.autoAlfaEnabled) return;
    const args = {
      p_user: this.user,
      p_account: route.accountId,
      p_batch: batch,
      p_message: message,
      p_attachment: attachmentKey(ref),
      p_lease: lease,
    };
    const check = async (confirm: boolean) =>
      await this.request("rpc/gmail_alfa_check", {
        method: "POST",
        body: JSON.stringify({ ...args, p_confirm: confirm }),
      });
    const initial = await check(false);
    if (initial === "completed") return;
    if (initial === "review_duplicates") {
      throw new GmailError("auto_review_duplicates");
    }
    if (initial !== "ready") throw new GmailError("auto_not_ready");
    const candidates = async (): Promise<Group[]> => {
      const rows = await this.request("rpc/gmail_alfa_ai_candidates", {
        method: "POST",
        body: JSON.stringify({ p_user: this.user, p_batch: batch }),
      });
      if (!Array.isArray(rows)) throw new GmailError("auto_ai_unavailable");
      return rows.map((r) => ({
        groupId: r.group_id,
        merchant: r.merchant,
        kind: r.kind,
      }));
    };
    const rows = await candidates();
    if (rows.length) {
      if (!this.geminiKey) throw new GmailError("auto_ai_unavailable");
      const token = crypto.randomUUID();
      const rpc = async (name: string, args: Record<string, unknown>) =>
        await this.request(`rpc/${name}`, {
          method: "POST",
          body: JSON.stringify(args),
        });
      if (
        await rpc("ai_reserve", { p_user: this.user, p_token: token }) !== true
      ) {
        throw new GmailError("auto_ai_unavailable");
      }
      try {
        const result = await queryGemini(
          this.geminiKey,
          rows.slice(0, MAX_GROUPS),
          fetch,
          {
            claim: async (model) => {
              const wait = await rpc("ai_claim_model", { p_model: model });
              if (
                typeof wait !== "number" || !Number.isFinite(wait)
              ) throw new Error("invalid quota");
              return wait;
            },
            limited: async (model) => {
              await rpc("ai_pause_model", { p_model: model });
            },
          },
        );
        await rpc("ai_store_results", {
          p_user: this.user,
          p_batch: batch,
          p_token: token,
          p_results: result.suggestions,
          p_model: result.model,
        });
      } catch {
        throw new GmailError("auto_ai_unavailable");
      } finally {
        await rpc("ai_release", { p_user: this.user, p_token: token }).catch(
          () => {},
        );
      }
      if ((await candidates()).length) throw new GmailError("auto_ai_pending");
    }
    const final = await check(true);
    if (final === "review_duplicates") {
      throw new GmailError("auto_review_duplicates");
    }
    if (final !== "completed") throw new GmailError("auto_not_ready");
  }
  async prepare(
    route: Route,
    bytes: Uint8Array,
    filename: string,
  ): Promise<{ batch: string }> {
    const encrypted = bytes.length >= 8 &&
      [0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1].every((b, i) =>
        bytes[i] === b
      );
    if (encrypted && route.bankCode !== "acba_am") {
      throw new GmailError("unsupported_encrypted");
    }
    if (encrypted && (!this.acbaPassword || this.acbaPassword.length > 255)) {
      throw new GmailError("acba_password_missing");
    }
    let binary = "";
    for (let i = 0; i < bytes.length; i += 8192) {
      binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
    }
    const req = new Request("http://localhost/internal", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        account_id: route.accountId,
        filename,
        file_base64: btoa(binary),
        ...(encrypted ? { password: this.acbaPassword } : {}),
      }),
    });
    const response = await handleImport(req, this.user);
    if (!response.ok) {
      const data = await response.json().catch(() => ({}));
      if (encrypted && data?.error === "Неверный пароль от выписки.") {
        throw new GmailError("acba_password_invalid");
      }
      if (
        data?.error ===
          "Формат XLSX не соответствует поддерживаемой выписке Ameria."
      ) {
        throw new GmailError("ameria_format_unsupported");
      }
      if (
        data?.error ===
          "Формат XLSX не соответствует поддерживаемой выписке ACBA."
      ) {
        throw new GmailError("acba_format_unsupported");
      }
      if (
        data?.error ===
          "Валюта карты в выписке не совпадает с валютой выбранного счёта." ||
        data?.error ===
          "Валюта счёта в выписке не совпадает с валютой выбранного счёта."
      ) {
        throw new GmailError("statement_currency_mismatch");
      }
      if (
        data?.error === "Для выписки по счёту выберите банковский счёт ACBA."
      ) {
        throw new GmailError("wrong_account");
      }
      if (
        data?.error ===
          "Не удалось расшифровать файл: формат защиты не поддерживается или файл повреждён."
      ) {
        throw new GmailError("encryption_unsupported");
      }
      throw new GmailError("import_failed");
    }
    const parsed = await response.json();
    if (typeof parsed.id !== "string" || !uuid.test(parsed.id)) {
      throw new GmailError("import_failed");
    }
    const q = new URLSearchParams({
      select: "account_id",
      id: `eq.${parsed.id}`,
      user_id: `eq.${this.user}`,
      limit: "1",
    });
    const batch = await this.request("import_batches?" + q);
    if (
      !Array.isArray(batch) || batch.length !== 1 ||
      batch[0].account_id !== route.accountId
    ) throw new GmailError("wrong_account");
    return { batch: parsed.id };
  }
}
