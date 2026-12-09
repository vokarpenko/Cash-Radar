const encoder = new TextEncoder();

export function base64url(bytes: Uint8Array<ArrayBuffer>): string {
  return btoa(String.fromCharCode(...bytes)).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

export function randomString(): string {
  return base64url(crypto.getRandomValues(new Uint8Array(32)));
}

export function decode(value: string): Uint8Array<ArrayBuffer> {
  if (!/^[a-zA-Z0-9_-]+$/.test(value)) throw new Error("invalid encoding");
  const bytes = Uint8Array.from(atob(value.replaceAll("-", "+").replaceAll("_", "/")), (c) => c.charCodeAt(0));
  if (base64url(bytes) !== value) throw new Error("noncanonical encoding");
  return bytes;
}

export function signingMessage(
  audience: string,
  operation: string,
  device: string,
  challenge: string,
  nonce: string,
  fields: string[],
): Uint8Array<ArrayBuffer> {
  return encoder.encode(
    JSON.stringify(["CashRadar fast login v1", audience, operation, device, challenge, nonce, ...fields]),
  );
}

// Android's ECDSA provider emits a DER sequence of two integers. WebCrypto
// expects the fixed-width concatenation r || s.
function signatureBytes(der: Uint8Array<ArrayBuffer>): Uint8Array<ArrayBuffer> {
  if (der.length < 8 || der.length > 72 || der[0] !== 0x30 || der[1] !== der.length - 2) {
    throw new Error("invalid signature");
  }
  const raw = new Uint8Array(64);
  let offset = 2;
  for (let i = 0; i < 2; i++) {
    if (der[offset++] !== 2) throw new Error("invalid integer");
    const length = der[offset++];
    const end = offset + length;
    if (!length || length > 33 || end > der.length || der[offset] >= 128) throw new Error("invalid integer");
    if (length > 1 && der[offset] === 0) {
      if (der[offset + 1] < 128) throw new Error("invalid padding");
      offset++;
    }
    if (end - offset > 32) throw new Error("invalid length");
    raw.set(der.subarray(offset, end), (i + 1) * 32 - (end - offset));
    offset = end;
  }
  if (offset !== der.length) throw new Error("trailing data");
  return raw;
}

export async function verify(
  publicKey: unknown,
  signature: unknown,
  message: Uint8Array<ArrayBuffer>,
): Promise<boolean> {
  if (
    typeof publicKey !== "string" || publicKey.length > 160 ||
    typeof signature !== "string" || signature.length > 100
  ) return false;
  try {
    const key = await crypto.subtle.importKey(
      "spki",
      decode(publicKey),
      { name: "ECDSA", namedCurve: "P-256" },
      false,
      ["verify"],
    );
    return await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      signatureBytes(decode(signature)),
      message,
    );
  } catch {
    return false;
  }
}

function hex(bytes: ArrayBuffer): string {
  return Array.from(new Uint8Array(bytes), (n) => n.toString(16).padStart(2, "0")).join("");
}

export async function verifier(pepper: CryptoKey, device: string, pin: string): Promise<string> {
  const salt = encoder.encode(`CashRadar PIN verifier v1:${device}`);
  const secret = await crypto.subtle.sign("HMAC", pepper, encoder.encode(JSON.stringify([device, pin])));
  const material = await crypto.subtle.importKey("raw", secret, "PBKDF2", false, ["deriveBits"]);
  return hex(
    await crypto.subtle.deriveBits({ name: "PBKDF2", hash: "SHA-256", iterations: 210_000, salt }, material, 256),
  );
}

export function importPepper(secret: string): Promise<CryptoKey> {
  const bytes = decode(secret);
  if (bytes.length !== 32) throw new Error("invalid pepper");
  return crypto.subtle.importKey("raw", bytes, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
}

export async function assertion(
  key: CryptoKey,
  kid: string,
  issuer: string,
  audience: string,
  owner: string,
  email: string,
): Promise<{ id_token: string; nonce: string }> {
  const nonce = randomString();
  const now = Math.floor(Date.now() / 1000);
  const header = base64url(encoder.encode(JSON.stringify({ alg: "RS256", kid, typ: "JWT" })));
  const body = base64url(encoder.encode(JSON.stringify({
    iss: issuer,
    aud: audience,
    sub: owner,
    email,
    email_verified: true,
    iat: now,
    exp: now + 25,
    nonce: hex(await crypto.subtle.digest("SHA-256", encoder.encode(nonce))),
  })));
  const input = `${header}.${body}`;
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, encoder.encode(input));
  return { id_token: `${input}.${base64url(new Uint8Array(signature))}`, nonce };
}

export function jwtClaims(jwt: string): Record<string, unknown> {
  return JSON.parse(new TextDecoder().decode(decode(jwt.split(".")[1])));
}
