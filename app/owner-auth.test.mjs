import test from "node:test";
import assert from "node:assert/strict";
import { randomBytes, scryptSync } from "node:crypto";
import { ownerAuth } from "./owner-auth.mjs";

const basic = (password, username = "owner") =>
  "Basic " + Buffer.from(username + ":" + password).toString("base64");

test("existing owner tokens still work and require the owner username", async () => {
  const token = randomBytes(32).toString("hex");
  const check = ownerAuth(token);
  assert.equal(await check(basic(token)), true);
  assert.equal(await check(basic(token,"member")), false);
  assert.equal(await check(undefined), false);
  assert.throws(() => ownerAuth("short"));
  assert.throws(() => ownerAuth("sat-scrypt-v1." + token));
});

test("only the chosen password works, including concurrent browser requests", async () => {
  const password = "bárco: a random password";
  const salt = randomBytes(16);
  const key = scryptSync(password, salt, 32, {N:32768, r:8, p:3, maxmem:67108864});
  const verifier = "sat-scrypt-v1." + salt.toString("hex") + "." + key.toString("hex");
  const check = ownerAuth(verifier);
  assert.equal(await check(basic(verifier)), false);
  assert.equal(await check(basic(password, "guest")), false);
  assert.equal(await check("Bearer " + password), false);
  assert.equal(await check(undefined), false);
  const valid = basic(password);
  const fresh = ownerAuth(verifier);
  assert.deepEqual(await Promise.all([fresh(basic(password+"x")), fresh(valid)]), [false, true]);
  assert.deepEqual(await Promise.all([check(valid), check(valid), check(basic(password+"x"))]),
    [true, true, false]);
  assert.equal(await check(valid), true);
  assert.equal(await check(basic(password+"x")), false);
});
