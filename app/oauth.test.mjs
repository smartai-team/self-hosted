import assert from "node:assert/strict";
import test from "node:test";
import { DatabaseSync } from "node:sqlite";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { randomBytes, createHash } from "node:crypto";
import { oauthClients } from "./oauth.mjs";
test("owner OAuth binds browser, connector, PKCE, origin and credential scope, then refreshes and disconnects", async (t) => {
  const db = new DatabaseSync(":memory:");
  const dir = mkdtempSync(join(tmpdir(), "sat-oauth-"));
  t.after(() => {
    db.close();
    rmSync(dir, { recursive: true, force: true });
  });
  const file = join(dir, "config.json");
  const fixture = { clientId: "client-test", clientSecret: "fake-only" };
  writeFileSync(file, JSON.stringify({ gmail: fixture, gcal: fixture }));
  const env = {
    SAT_PUBLIC_ORIGIN: "https://workspace.example",
    SAT_OAUTH_FILE: file,
    SAT_OAUTH_KEY: randomBytes(32).toString("hex"),
  };
  let exchanges = 0,
    reads = 0,
    challenge;
  const mock = async (url, init) => {
    assert.equal(init.redirect, "error");
    if (url.hostname === "oauth2.googleapis.com") {
      exchanges++;
      assert.equal(init.body.get("client_secret"), "fake-only");
      if (exchanges === 1) {
        assert.equal(
          createHash("sha256")
            .update(init.body.get("code_verifier"))
            .digest("base64url"),
          challenge,
        );
        assert.equal(
          init.body.get("redirect_uri"),
          "https://workspace.example/oauth/callback/gmail",
        );
        return Response.json({
          access_token: "synthetic-initial",
          refresh_token: "synthetic-refresh",
          token_type: "Bearer",
          expires_in: 1,
        });
      }
      assert.equal(init.body.get("refresh_token"), "synthetic-refresh");
      return Response.json({
        access_token: "synthetic-second",
        token_type: "bearer",
        expires_in: 1800,
      });
    }
    assert.equal(url.hostname, "gmail.googleapis.com");
    assert.equal(init.headers.Authorization, "Bearer synthetic-second");
    reads++;
    return Response.json({ labels: ["Support"] });
  };
  const api = oauthClients(db, env, mock);
  assert.equal(api.catalog([]).length, 131);
  const { url, cookie } = api.begin("gmail");
  assert.match(cookie, /Secure; HttpOnly; SameSite=Lax/);
  assert.ok(!url.includes("fake-only"));
  const params = new URL(url).searchParams;
  challenge = params.get("code_challenge");
  const proof = cookie.split(";")[0];
  const query = new URLSearchParams({
    code: "example",
    state: params.get("state"),
  });
  await assert.rejects(
    api.callback("gmail", query, "", "workspace.example"),
    /INVALID_SESSION/,
  );
  await assert.rejects(
    api.callback("gcal", query, proof, "workspace.example"),
    /INVALID_SESSION/,
  );
  await assert.rejects(
    api.callback("gmail", query, proof, "elsewhere.example"),
    /INVALID_SESSION/,
  );
  assert.equal(exchanges, 0);
  await api.callback("gmail", query, proof, "workspace.example");
  await assert.rejects(
    api.callback("gmail", query, proof, "workspace.example"),
    /INVALID_SESSION/,
  );
  assert.equal(api.connected("gmail"), true);
  const resumed = oauthClients(db, env, mock);
  const results = await Promise.all(
    [1, 2].map(() => resumed.read("gmail", new AbortController().signal)),
  );
  assert.match(results[0], /Support/);
  assert.equal(exchanges, 2);
  assert.equal(reads, 2);
  assert.doesNotMatch(
    JSON.stringify(db.prepare("SELECT * FROM oauth_grants").all()),
    /synthetic|fake-only/,
  );
  assert.doesNotMatch(JSON.stringify(api.catalog([])), /synthetic|fake-only/);
  writeFileSync(
    file,
    JSON.stringify({ gmail: { ...fixture, url: "https://changed.invalid/" } }),
  );
  assert.equal(oauthClients(db, env, mock).connected("gmail"), false);
  resumed.disconnect("gmail");
  await assert.rejects(
    api.read("gmail", new AbortController().signal),
    /REAUTHORIZE/,
  );
});
