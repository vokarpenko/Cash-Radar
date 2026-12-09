import { createHmac, generateKeyPairSync, sign } from "node:crypto";
import { jwtClaims, signingMessage } from "../functions/fast-login/crypto.ts";

function testEnvironment(variable: string): string | undefined {
  const permission = Deno.permissions.querySync({ name: "env", variable });
  return permission.state === "granted" ? Deno.env.get(variable) : undefined;
}

const api = testEnvironment("CASHRADAR_TEST_API_URL");
const endpoint = testEnvironment("CASHRADAR_TEST_FAST_URL");
const anon = testEnvironment("SUPABASE_ANON_KEY");
const service = testEnvironment("SUPABASE_SERVICE_ROLE_KEY");

function local(url: string | undefined): url is string {
  return !!url && ["127.0.0.1", "localhost"].includes(new URL(url).hostname);
}

function check(ok: unknown, message: string): asserts ok {
  if (!ok) throw new Error(message);
}

function keyPair() {
  const { publicKey, privateKey } = generateKeyPairSync("ec", { namedCurve: "prime256v1" });
  return {
    publicKey: publicKey.export({ type: "spki", format: "der" }).toString("base64url"),
    sign: (data: Uint8Array) => sign("sha256", data, privateKey).toString("base64url"),
  };
}

function totp(secret: string): string {
  const alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
  const bits = [...secret].map((char) => alphabet.indexOf(char).toString(2).padStart(5, "0")).join("");
  const bytes = Uint8Array.from((bits.match(/.{8}/g) ?? []).map((byte) => parseInt(byte, 2)));
  const counter = new Uint8Array(8);
  new DataView(counter.buffer).setBigUint64(0, BigInt(Math.floor(Date.now() / 30_000)));
  const digest = createHmac("sha1", bytes).update(counter).digest();
  const offset = digest[digest.length - 1] & 15;
  return String((digest.readUInt32BE(offset) & 0x7fffffff) % 1_000_000).padStart(6, "0");
}

type Result = Record<string, any>; // Test adapter for Supabase's several JSON response shapes.

Deno.test({
  name: "Android fast login through local Edge, PostgREST and GoTrue",
  ignore: !local(api) || !local(endpoint) || !anon || !service,
  async fn(t) {
    const password = `Original-${crypto.randomUUID()}`;
    const email = `fast-${crypto.randomUUID()}@example.test`;
    const pin = "0074";
    const newPin = "9012";
    const device = crypto.randomUUID();
    const keys = keyPair();
    let bio = keyPair();
    let owner: string | undefined;
    let ordinary: Result;
    let quick: Result;

    async function request(
      url: string,
      { method = "POST", token, key = anon, data }: {
        method?: string;
        token?: string;
        key?: string;
        data?: Result;
      } = {},
    ): Promise<{ status: number; body: Result }> {
      const response = await fetch(url, {
        method,
        headers: {
          "Content-Type": "application/json",
          ...(key ? { apikey: key } : {}),
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        body: data ? JSON.stringify(data) : undefined,
      });
      const text = await response.text();
      return { status: response.status, body: text ? JSON.parse(text) : {} };
    }
    const auth = (path: string, data?: Result, token?: string, method?: string) =>
      request(`${api}/auth/v1/${path}`, { data, token, method, key: token === service ? service : anon });
    const fast = async (data: Result, token?: string) => (await request(endpoint!, { data, token })).body;

    async function signed(
      operation: string,
      deviceId = device,
      data: Result = {},
      token?: string,
      pinSigner = keys,
      biometricSigner = bio,
    ): Promise<Result> {
      const status = await fast({ action: "challenge", device: deviceId, operation }, token);
      if (!status.challenge) return status;
      const fields: string[] = [];
      if (data.pin !== undefined) fields.push(data.pin);
      if (operation === "enroll") fields.push(data.pinKey, data.biometricKey ?? "");
      if (operation === "enable-biometric") fields.push(data.biometricKey);
      const message = signingMessage(status.audience, operation, deviceId, status.challenge, status.nonce, fields);
      return {
        action: "verify",
        operation,
        device: deviceId,
        challenge: status.challenge,
        ...data,
        signature: (operation === "biometric" ? biometricSigner : pinSigner).sign(message),
        ...(data.biometricKey ? { biometricSignature: biometricSigner.sign(message) } : {}),
      };
    }
    async function enroll(deviceId = device, pass = password) {
      const token = ordinary.access_token;
      const proof = await signed("enroll", deviceId, {
        pin,
        password: pass,
        pinKey: keys.publicKey,
        biometricKey: bio.publicKey,
      }, token);
      return proof.code ? proof : await fast(proof, token);
    }

    try {
      const user = await auth("admin/users", { email, password, email_confirm: true }, service);
      check(user.status === 200 || user.status === 201, `test account creation: ${user.status}`);
      owner = user.body.id;
      ordinary = (await auth("token?grant_type=password", { email, password })).body;
      check(ordinary.access_token, "ordinary login failed");

      await t.step("unauthorized management and RPC permissions", async () => {
        const requestData = { action: "list", args: {} };
        const publicRpc = await request(`${api}/rest/v1/rpc/cash_radar_fast_login`, { data: requestData });
        const userRpc = await request(`${api}/rest/v1/rpc/cash_radar_fast_login`, {
          data: requestData,
          token: ordinary.access_token,
        });
        check(publicRpc.status >= 400 && userRpc.status >= 400, "public or authenticated RPC permission");
        check((await fast({ action: "list" })).code === "ordinary_login_required", "owner check");
        check((await enroll(device, password + "wrong")).code === "invalid_password", "password reauthentication");
        check((await enroll()).ok, "enrollment failed");
      });

      await t.step("new native Auth session, proof binding and single use", async () => {
        const proof = await signed("pin", device, { pin });
        check((await fast({ ...proof, operation: "biometric" })).code, "purpose substitution");
        check((await fast({ ...proof, pin: newPin })).code === "invalid_proof", "PIN substitution");
        check((await fast({ ...proof, device: crypto.randomUUID() })).code, "device substitution");
        const alien = await signed("pin", device, { pin }, undefined, keyPair());
        check((await fast(alien)).code === "invalid_proof", "wrong key accepted");

        const concurrent = await Promise.all([fast(proof), fast(proof)]);
        const accepted = concurrent.filter((x) => x.session);
        check(
          accepted.length === 1,
          "same challenge was accepted more or less than once: " +
            concurrent.map((x) => x.session ? "session" : x.code).join(", "),
        );
        quick = accepted[0].session;
        const original = jwtClaims(ordinary.access_token);
        const current = jwtClaims(quick.access_token);
        check(
          current.sub === owner && current.aal === "aal1" && current.session_id !== original.session_id,
          "session claims",
        );
        check(
          (await auth("user", undefined, quick.access_token, "GET")).status === 200,
          "GoTrue rejected new session",
        );
        const refresh = await auth("token?grant_type=refresh_token", { refresh_token: quick.refresh_token });
        check(refresh.status === 200, "new session cannot be refreshed normally");
        quick = refresh.body;
        check(jwtClaims(quick.access_token).session_id === current.session_id, "refresh changed session identity");
        check((await fast(proof)).code === "expired", "replay was not rejected");
      });

      await t.step("concurrent wrong PINs lock the PIN until password reset", async () => {
        const proofs = await Promise.all(Array.from({ length: 6 }, () => signed("pin", device, { pin: "1234" })));
        const results = await Promise.all(proofs.map((proof) => fast(proof)));
        check(results.filter((x) => x.code === "invalid_pin").length === 4, "failure count was not serialized");
        check(results.filter((x) => x.code === "pin_locked").length === 2, "lock did not persist");
        check((await signed("pin", device, { pin })).code === "pin_locked", "correct PIN bypassed lock");
        const proof = await signed("change-pin", device, { pin: newPin, password }, ordinary.access_token);
        check((await fast(proof, ordinary.access_token)).ok, "PIN change failed");
        check((await fast(await signed("pin", device, { pin }))).code === "invalid_pin", "former PIN works");
        const changed = await fast(await signed("pin", device, { pin: newPin }));
        check(changed.session, "new PIN failed");
        check(
          (await auth("token?grant_type=refresh_token", { refresh_token: quick.refresh_token })).status >= 400,
          "replaced session remains refreshable",
        );
        quick = changed.session;
      });

      await t.step("biometric proof rotation and removal", async () => {
        const accepted = await fast(await signed("biometric"));
        check(accepted.session, "registered biometrics rejected");
        const stale = await signed("biometric");
        const former = bio;
        bio = keyPair();
        const token = ordinary.access_token;
        const replace = await signed("enable-biometric", device, { biometricKey: bio.publicKey, password }, token);
        check((await fast(replace, token)).ok, "biometric replacement failed");
        check((await fast(stale)).code === "expired", "old challenge survived key replacement");
        check(
          (await fast(await signed("biometric", device, {}, undefined, keys, former))).code === "invalid_proof",
          "old biometric key works on fresh challenge",
        );
        const acceptedNew = await fast(await signed("biometric"));
        check(acceptedNew.session, "replacement biometric key rejected");
        const disable = await signed("disable-biometric", device, { password }, token);
        check((await fast(disable, token)).ok, "biometric removal failed");
        check((await signed("biometric")).code === "unavailable", "disabled biometric can request a challenge");
        quick = acceptedNew.session;
      });

      await t.step("remote revoke cancels pending challenges and refresh", async () => {
        const pending = await signed("pin", device, { pin: newPin });
        check((await fast({ action: "revoke", device }, ordinary.access_token)).ok, "remote revoke failed");
        check((await fast(pending)).code === "unavailable", "revoked proof accepted");
        check(
          (await auth("token?grant_type=refresh_token", { refresh_token: quick.refresh_token })).status >= 400,
          "revoked session can refresh",
        );
      });

      await t.step("password change and global signout invalidate device credentials", async () => {
        const afterPassword = crypto.randomUUID();
        check((await enroll(afterPassword)).ok, "second enrollment failed");
        const changed = password + "new";
        const change = await auth("user", { password: changed }, ordinary.access_token, "PUT");
        check(change.status === 200, `password change: ${change.status}`);
        check(
          (await signed("pin", afterPassword, { pin })).code === "unavailable",
          "password change retained enrollment",
        );
        ordinary = (await auth("token?grant_type=password", { email, password: changed })).body;
        const afterGlobal = crypto.randomUUID();
        check((await enroll(afterGlobal, changed)).ok, "enrollment before global logout");
        const active = (await fast(await signed("pin", afterGlobal, { pin }))).session;
        check(active, "global signout fixture fast session");
        check((await auth("logout?scope=global", {}, ordinary.access_token)).status === 204, "global signout");
        check(
          (await signed("pin", afterGlobal, { pin })).code === "unavailable",
          "global signout retained enrollment",
        );
        check(
          (await auth("token?grant_type=refresh_token", { refresh_token: active.refresh_token })).status >= 400,
          "global signout retained fast refresh token",
        );
      });

      await t.step("verified TOTP revokes fast login and ordinary MFA issues aal2", async () => {
        const changed = password + "new";
        ordinary = (await auth("token?grant_type=password", { email, password: changed })).body;
        const beforeMfa = crypto.randomUUID();
        check((await enroll(beforeMfa, changed)).ok, "enrollment before MFA");
        const token = ordinary.access_token;
        const factor = await auth("factors", { factor_type: "totp" }, token);
        check(factor.status === 200, `TOTP enrollment: ${factor.status}`);
        const chal = await auth(`factors/${factor.body.id}/challenge`, {}, token);
        check(chal.status === 200, `TOTP challenge: ${chal.status}`);
        const verified = await auth(`factors/${factor.body.id}/verify`, {
          challenge_id: chal.body.id,
          code: totp(factor.body.totp.secret),
        }, token);
        check(
          verified.status === 200 && jwtClaims(verified.body.access_token).aal === "aal2",
          "normal MFA did not issue aal2",
        );
        check(
          (await signed("pin", beforeMfa, { pin })).code === "unavailable",
          "new MFA factor retained earlier enrollment",
        );
        const mfaDevice = crypto.randomUUID();
        check(
          (await fast({ action: "challenge", operation: "enroll", device: mfaDevice }, verified.body.access_token))
            .code ===
            "mfa_required",
          "MFA account can enroll in fast login",
        );
        check(
          (await auth(`admin/users/${owner}`, undefined, service, "DELETE")).status === 200,
          "account deletion",
        );
        check(
          (await signed("pin", beforeMfa, { pin })).code === "unavailable",
          "deleted account retained enrollment",
        );
        owner = undefined;
      });
    } finally {
      if (owner) await auth(`admin/users/${owner}`, undefined, service, "DELETE");
    }
  },
});
