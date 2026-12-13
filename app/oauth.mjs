import {
  createCipheriv,
  createDecipheriv,
  createHash,
  randomBytes,
} from "node:crypto";
import { readFileSync } from "node:fs";
import { z } from "zod";
import { readEndpoint } from "./integrations.mjs";
import catalog from "./connector-catalog.json" with { type: "json" };
const google = {
  authorize: "https://accounts.google.com/o/oauth2/v2/auth",
  token: "https://oauth2.googleapis.com/token",
};
const defaults = {
  gmail: {
    ...google,
    scope: "https://www.googleapis.com/auth/gmail.labels",
    url: "https://gmail.googleapis.com/gmail/v1/users/me/labels",
  },
  "google-drive": {
    ...google,
    scope: "https://www.googleapis.com/auth/drive.metadata.readonly",
    url: "https://www.googleapis.com/drive/v3/files?pageSize=20&fields=files(id,name,mimeType,modifiedTime)",
  },
  gcal: {
    ...google,
    scope: "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
    url: "https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=20",
  },
  github: {
    authorize: "https://github.com/login/oauth/authorize",
    token: "https://github.com/login/oauth/access_token",
    scope: "read:user",
    url: "https://api.github.com/user",
  },
};
const nonce = () => randomBytes(32).toString("base64url");
const digest = (s) => createHash("sha256").update(s).digest("base64url");
const endpoint = z
  .string()
  .url()
  .refine((s) => {
    const u = new URL(s);
    return u.protocol === "https:" && !u.username && !u.password && !u.hash;
  });
const client = z.strictObject({
  clientId: z.string().min(1),
  clientSecret: z.string().min(1),
  authorize: endpoint,
  token: endpoint,
  url: endpoint,
  scope: z.string().max(1024),
});
const expire = (ms) => Date.now() + ms;
const cookie = "__Host-sat-auth";
const cookieFlags = "; Path=/; Secure; HttpOnly; SameSite=Lax";
// Operator-controlled config is read once. Credentials and URLs never come from agent tool arguments.
export function oauthClients(db, env, send = fetch) {
  let generation = 0;
  const installed = new Map(),
    pending = new Map(),
    refreshing = new Map();
  const origin = env.SAT_PUBLIC_ORIGIN;
  const key = env.SAT_OAUTH_KEY;
  if (env.SAT_OAUTH_FILE) {
    if (
      !/^[a-f0-9]{64}$/i.test(key || "") ||
      !origin ||
      endpoint.parse(origin) !== new URL(origin).origin
    )
      throw Error("INVALID_OAUTH_SETUP");
    const config = JSON.parse(readFileSync(env.SAT_OAUTH_FILE, "utf8"));
    for (const [id, v] of Object.entries(config)) {
      if (!catalog.some((c) => c.id === id)) throw Error("UNKNOWN_CONNECTOR");
      const c = client.parse({ ...defaults[id], ...v });
      if (new URL(c.authorize).search || new URL(c.token).search)
        throw Error("INVALID_OAUTH_SETUP");
      installed.set(id, {
        ...c,
        redirect: origin + "/oauth/callback/" + id,
        tag: digest(JSON.stringify([origin, id, c])),
      });
    }
  }
  db.exec(
    "CREATE TABLE IF NOT EXISTS oauth_grants(id TEXT PRIMARY KEY, tag TEXT NOT NULL, ciphertext TEXT NOT NULL)",
  );
  const current = (id) =>
    db.prepare("SELECT * FROM oauth_grants WHERE id=?").get(id);
  const connected = (id) =>
    installed.has(id) && installed.get(id).tag === current(id)?.tag;
  function seal(c, value) {
    const iv = randomBytes(12),
      cipher = createCipheriv("aes-256-gcm", Buffer.from(key, "hex"), iv);
    cipher.setAAD(Buffer.from(c.tag));
    const data = Buffer.concat([
      cipher.update(JSON.stringify(value), "utf8"),
      cipher.final(),
    ]);
    return Buffer.concat([iv, cipher.getAuthTag(), data]).toString("base64");
  }
  function unseal(c, row) {
    const data = Buffer.from(row.ciphertext, "base64");
    const cipher = createDecipheriv(
      "aes-256-gcm",
      Buffer.from(key, "hex"),
      data.subarray(0, 12),
    );
    cipher.setAAD(Buffer.from(c.tag));
    cipher.setAuthTag(data.subarray(12, 28));
    return JSON.parse(
      Buffer.concat([cipher.update(data.subarray(28)), cipher.final()]),
    );
  }
  async function exchange(c, fields) {
    const res = await send(new URL(c.token), {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(15000),
      headers: {
        accept: "application/json",
        "content-type": "application/x-www-form-urlencoded",
      },
      body: new URLSearchParams({
        client_id: c.clientId,
        client_secret: c.clientSecret,
        ...fields,
      }),
    });
    if (!res.ok) throw Error("OAUTH_REAUTHORIZE");
    const data = await res.json();
    if (
      !data.access_token ||
      typeof data.access_token !== "string" ||
      data.error ||
      data.token_type?.toLowerCase() !== "bearer"
    )
      throw Error("OAUTH_REAUTHORIZE");
    const seconds = data.expires_in == null ? null : Number(data.expires_in);
    if (seconds !== null && (!Number.isFinite(seconds) || seconds <= 0))
      throw Error("OAUTH_REAUTHORIZE");
    return {
      access: data.access_token,
      refresh: data.refresh_token || fields.refresh_token || null,
      expires: seconds == null ? null : expire(seconds * 1000),
    };
  }
  function begin(id) {
    const c = installed.get(id);
    if (!c) throw Error("OAUTH_NOT_CONFIGURED");
    const state = nonce(),
      proof = nonce(),
      verifier = nonce();
    generation++;
    pending.clear();
    pending.set(state, {
      id,
      verifier,
      proof: digest(proof),
      until: expire(600000),
    });
    const url = new URL(c.authorize);
    url.search = new URLSearchParams({
      client_id: c.clientId,
      redirect_uri: c.redirect,
      response_type: "code",
      scope: c.scope,
      state,
      code_challenge: digest(verifier),
      code_challenge_method: "S256",
      ...(c.authorize === google.authorize
        ? { access_type: "offline", prompt: "consent" }
        : {}),
    });
    return {
      url: url.href,
      cookie: cookie + "=" + proof + cookieFlags + "; Max-Age=600",
    };
  }
  async function callback(id, query, header, host) {
    const c = installed.get(id),
      state = query.get("state"),
      attempt = pending.get(state);
    const token = header
      ?.split(/;\s*/)
      .find((x) => x.startsWith(cookie + "="))
      ?.slice(cookie.length + 1);
    if (
      !attempt ||
      attempt.id !== id ||
      attempt.until < Date.now() ||
      !token ||
      attempt.proof !== digest(token) ||
      host !== new URL(origin).host
    )
      throw Error("OAUTH_INVALID_SESSION");
    pending.delete(state);
    if (
      query.has("error") ||
      !query.get("code") ||
      query.getAll("code").length !== 1
    )
      throw Error("OAUTH_DENIED");
    const currentGeneration = generation;
    const result = await exchange(c, {
      grant_type: "authorization_code",
      code: query.get("code"),
      code_verifier: attempt.verifier,
      redirect_uri: c.redirect,
    });
    if (currentGeneration !== generation) throw Error("OAUTH_SESSION_REPLACED");
    db.prepare("INSERT OR REPLACE INTO oauth_grants VALUES(?,?,?)").run(
      id,
      c.tag,
      seal(c, result),
    );
    return cookie + "=" + cookieFlags + "; Max-Age=0";
  }
  async function access(id) {
    const c = installed.get(id),
      row = current(id);
    if (!row || row.tag !== c.tag) throw Error("OAUTH_REAUTHORIZE");
    const grant = unseal(c, row);
    if (!grant.expires || grant.expires > expire(30000)) return grant.access;
    if (!grant.refresh) throw Error("OAUTH_REAUTHORIZE");
    const next = await exchange(c, {
      grant_type: "refresh_token",
      refresh_token: grant.refresh,
    });
    if (
      !db
        .prepare(
          "UPDATE oauth_grants SET ciphertext=? WHERE id=? AND ciphertext=?",
        )
        .run(seal(c, next), id, row.ciphertext).changes
    )
      throw Error("OAUTH_REAUTHORIZE");
    return next.access;
  }
  return {
    begin,
    callback,
    connected,
    has: (id) => installed.has(id),
    disconnect(id) {
      generation++;
      pending.clear();
      db.prepare("DELETE FROM oauth_grants WHERE id=?").run(id);
    },
    catalog(names) {
      return catalog.map(({ id, title, category }) => ({
        id,
        title,
        category,
        status: installed.has(id)
          ? connected(id)
            ? "connected"
            : "authorize"
          : names.includes(id)
            ? "configured"
            : "setup",
      }));
    },
    async read(id, signal) {
      if (!installed.has(id)) throw Error("OAUTH_NOT_CONFIGURED");
      const currentGeneration = generation;
      if (!refreshing.has(id))
        refreshing.set(
          id,
          access(id).finally(() => refreshing.delete(id)),
        );
      const bearer = await refreshing.get(id);
      if (currentGeneration !== generation || !connected(id))
        throw Error("OAUTH_REAUTHORIZE");
      return readEndpoint(installed.get(id).url, bearer, signal, send);
    },
  };
}
