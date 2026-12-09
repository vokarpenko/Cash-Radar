import {
  assertion,
  decode,
  importPepper,
  jwtClaims,
  randomString,
  signingMessage,
  verifier,
  verify,
} from "./crypto.ts";

const provider = "custom:cashradar-fast-login";
const operations = new Set(["enroll", "pin", "biometric", "change-pin", "enable-biometric", "disable-biometric"]);
const management = new Set(["enroll", "change-pin", "enable-biometric", "disable-biometric"]);
const uuid = (value: unknown): value is string =>
  typeof value === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(value) && value.length === 36;
const validPin = (value: unknown): value is string =>
  typeof value === "string" && value.length === 4 && /^[0-9]{4}$/.test(value);
type Json = Record<string, unknown>;
const reply = (body: Json, status = 200) =>
  Response.json(body, {
    status,
    headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" },
  });
const failure = (code: string, status = 400) => reply({ code }, status);

function configuration() {
  const required = (name: string) => {
    const value = Deno.env.get(name);
    if (!value) throw new Error("missing configuration");
    return value;
  };
  const issuer = required("FAST_LOGIN_OIDC_ISSUER");
  const audience = required("FAST_LOGIN_OIDC_AUDIENCE");
  const jwk = JSON.parse(required("FAST_LOGIN_OIDC_PRIVATE_JWK")) as JsonWebKey & { kid: string };
  if (jwk.kty !== "RSA" || !jwk.n || !jwk.e || !jwk.d || !jwk.kid || decode(jwk.n).length < 256) {
    throw new Error("invalid signing key");
  }
  return {
    issuer,
    audience,
    jwk,
    url: required("SUPABASE_URL"),
    anon: required("SUPABASE_ANON_KEY"),
    service: required("SUPABASE_SERVICE_ROLE_KEY"),
    pepper: required("FAST_LOGIN_PIN_PEPPER"),
  };
}

async function limitedBody(req: Request): Promise<Json | null> {
  const reader = req.body?.getReader();
  if (!reader) return null;
  const buffer = new Uint8Array(4096);
  let offset = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value.byteLength + offset > buffer.byteLength) {
        await reader.cancel();
        return null;
      }
      buffer.set(value, offset);
      offset += value.byteLength;
    }
    const data = JSON.parse(new TextDecoder().decode(buffer.subarray(0, offset)));
    return data && typeof data === "object" && !Array.isArray(data) ? data : null;
  } catch {
    return null;
  }
}

Deno.serve(async (req) => {
  try {
    const config = configuration();
    const path = new URL(req.url).pathname;
    if (req.method === "GET" && path.endsWith("/oidc/.well-known/openid-configuration")) {
      return reply({
        issuer: config.issuer,
        jwks_uri: `${config.issuer}/jwks`,
        authorization_endpoint: `${config.issuer}/authorize`,
        token_endpoint: `${config.issuer}/token`,
        response_types_supported: ["code"],
        subject_types_supported: ["public"],
        id_token_signing_alg_values_supported: ["RS256"],
      });
    }
    if (req.method === "GET" && path.endsWith("/oidc/jwks")) {
      const { kty, kid, n, e } = config.jwk;
      return reply({ keys: [{ kty, kid, n, e, alg: "RS256", use: "sig" }] });
    }
    if (req.method !== "POST" || !path.endsWith("/fast-login")) return failure("unsupported", 405);

    const body = await limitedBody(req);
    if (!body) return failure("invalid_request");
    const { action, operation = "", device, challenge } = body;
    const adminAction = action === "list" || action === "revoke";
    if (
      !adminAction && (!operations.has(operation as string) ||
        (action !== "challenge" && action !== "verify"))
    ) return failure("invalid_request");
    if (action !== "list" && !uuid(device)) return failure("invalid_request");

    const auth = (endpoint: string, data?: Json, token?: string) =>
      fetch(`${config.url}/auth/v1/${endpoint}`, {
        method: data ? "POST" : "GET",
        headers: {
          apikey: config.anon,
          "Content-Type": "application/json",
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        body: data ? JSON.stringify(data) : undefined,
        redirect: "error",
        signal: AbortSignal.timeout(8_000),
      });
    const rpc = async (name: string, args: Json) => {
      const res = await fetch(`${config.url}/rest/v1/rpc/cash_radar_fast_login`, {
        method: "POST",
        headers: {
          apikey: config.service,
          Authorization: `Bearer ${config.service}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ action: name, args }),
        redirect: "error",
        signal: AbortSignal.timeout(8_000),
      });
      if (!res.ok) throw new Error("database unavailable");
      return await res.json() as Json;
    };
    const logout = async (token: unknown) => {
      if (typeof token === "string") {
        await auth("logout?scope=local", {}, token).catch(() => {});
      }
    };

    const args: Json = { device, operation, challenge };
    let user: Json | undefined;
    if (adminAction || management.has(operation as string)) {
      const token = (req.headers.get("authorization") ?? "").match(/^Bearer ([\w.-]+)$/)?.[1];
      if (!token) return failure("ordinary_login_required", 401);
      const res = await auth("user", undefined, token);
      if (!res.ok) return failure("ordinary_login_required", 401);
      user = await res.json();
      const claims = jwtClaims(token);
      if (!user || !uuid(user.id) || user.id !== claims.sub || !uuid(claims.session_id)) {
        return failure("ordinary_login_required", 401);
      }
      args.owner = user.id;
      args.caller = claims.session_id;
    }

    if (adminAction) return reply(await rpc(action, args));
    if (action === "challenge") {
      return reply({ ...await rpc("challenge", { ...args, nonce: randomString() }), audience: config.audience });
    }
    if (!uuid(challenge)) return failure("invalid_request");
    const proof = await rpc("proof", args);
    if (proof.code) return reply(proof);
    if (!uuid(device) || typeof operation !== "string" || typeof proof.nonce !== "string") {
      return failure("invalid_request");
    }

    const { pin, pinKey, biometricKey, signature, biometricSignature, password } = body;
    const withPin = operation === "enroll" || operation === "pin" || operation === "change-pin";
    if (withPin && !validPin(pin)) return failure("invalid_request");
    if (operation === "enroll" && typeof pinKey !== "string") return failure("invalid_request");
    if (operation === "enable-biometric" && typeof biometricKey !== "string") return failure("invalid_request");
    if (operation === "enroll" && biometricKey !== undefined && typeof biometricKey !== "string") {
      return failure("invalid_request");
    }
    const fields = [
      ...(withPin ? [pin as string] : []),
      ...(operation === "enroll" ? [pinKey as string, (biometricKey as string | undefined) ?? ""] : []),
      ...(operation === "enable-biometric" ? [biometricKey as string] : []),
    ];
    const message = signingMessage(config.audience, operation, device, challenge, proof.nonce, fields);
    const key = operation === "enroll" ? pinKey : operation === "biometric" ? proof.biometricKey : proof.pinKey;
    if (!await verify(key, signature, message)) return failure("invalid_proof");
    const registeringBiometric = operation === "enable-biometric" ||
      (operation === "enroll" && biometricKey !== undefined);
    if (
      registeringBiometric && (biometricKey === key || !await verify(biometricKey, biometricSignature, message))
    ) {
      return failure("invalid_proof");
    }
    if (withPin) args.verifier = await verifier(await importPepper(config.pepper), device, pin as string);

    if (user) {
      if (
        typeof password !== "string" || password.length === 0 || password.length > 1024 ||
        typeof user.email !== "string"
      ) return failure("invalid_request");
      const verified = await auth("token?grant_type=password", { email: user.email, password });
      if (verified.status >= 500) return failure("unavailable", 503);
      if (!verified.ok) return failure(verified.status === 429 ? "try_later" : "invalid_password");
      const session = await verified.json();
      try {
        const claims = jwtClaims(session.access_token);
        if (claims.sub !== user.id || !uuid(claims.session_id)) return failure("invalid_password");
        const result = await rpc("complete", {
          ...args,
          session: claims.session_id,
          ...(operation === "enroll" ? { pinKey } : {}),
          ...(registeringBiometric ? { biometricKey } : {}),
        });
        if (operation === "enroll" && result.ok === true) session.access_token = null; // Keep only the anchor row.
        return reply(result);
      } finally {
        await logout(session.access_token);
      }
    }

    // Consume the challenge and commit the PIN counter before contacting Auth.
    const grant = await rpc("complete", args);
    if (grant.code) return reply(grant);
    let token: unknown;
    let delivered = false;
    try {
      if (!uuid(grant.owner) || typeof grant.email !== "string") return failure("unavailable", 503);
      const key = await crypto.subtle.importKey(
        "jwk",
        config.jwk,
        { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
        false,
        ["sign"],
      );
      const oidc = await assertion(key, config.jwk.kid, config.issuer, config.audience, grant.owner, grant.email);
      // The ID token and its nonce never leave the server-to-server exchange.
      const exchange = await auth("token?grant_type=id_token", { provider, ...oidc });
      if (!exchange.ok) return failure(exchange.status === 429 ? "try_later" : "unavailable", 503);
      const session = await exchange.json();
      token = session.access_token;
      if (typeof token !== "string" || typeof session.refresh_token !== "string") {
        return failure("unavailable", 503);
      }
      const claims = jwtClaims(token);
      if (
        session.user?.id !== grant.owner || claims.sub !== grant.owner ||
        claims.aal !== "aal1" || !uuid(claims.session_id)
      ) return failure("unavailable", 503);
      const final = await rpc("finalize", { ...args, session: claims.session_id });
      if (final.ok !== true) return reply(final);
      delivered = true;
      return reply({ session });
    } finally {
      if (!delivered) {
        await Promise.allSettled([logout(token), rpc("abandon", args)]);
      }
    }
  } catch {
    return failure("unavailable", 503);
  }
});
