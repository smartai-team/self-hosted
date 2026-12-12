import test from "node:test";
import assert from "node:assert/strict";
import { computerSessions } from "./computer.mjs";
const body = {
  surface: "browser",
  app: "store",
  task: "Press Continue",
  elements: [
    { id: 0, role: "button", label: "Continue", press: true, write: false },
  ],
};
test("a scoped device can consume its reviewed proposal only once", async () => {
  let now = 0;
  const c = computerSessions(
    { configured: () => true, run: async () => '{"kind":"press","target":0}' },
    () => now,
  );
  const a = c.pair("browser"),
    other = c.pair("desktop");
  assert.ok(!Object.hasOwn(c.list()[0], "token"));
  await assert.rejects(c.next(other.token, body), /INVALID_OBSERVATION/);
  const first = await c.next(a.token, body),
    second = await c.next(a.token, body);
  assert.throws(() => c.consume(other.token, second.id), /PROPOSAL_STALE/);
  assert.throws(() => c.consume(a.token, first.id), /PROPOSAL_STALE/);
  assert.equal(c.consume(a.token, second.id).ok, true);
  assert.throws(() => c.consume(a.token, second.id), /PROPOSAL_STALE/);
  now = a.expires;
  await assert.rejects(c.next(a.token, body), /SESSION_EXPIRED/);
});
test("revoking an in-flight proposal prevents its return", async () => {
  let respond;
  const c = computerSessions({
    configured: () => true,
    run: () => new Promise((r) => (respond = r)),
  });
  const s = c.pair("browser");
  const p = c.next(s.token, body);
  await assert.rejects(c.next(s.token, body), /SESSION_BUSY/);
  c.revoke(s.id);
  respond('{"kind":"press","target":0}');
  await assert.rejects(p, /SESSION_EXPIRED/);
});
test("rejects an unavailable action and target", async () => {
  const c = computerSessions({
      configured: () => true,
      run: async () => '{"kind":"write","target":0,"text":"other"}',
    }),
    s = c.pair("browser");
  await assert.rejects(c.next(s.token, body), /INVALID_PROPOSAL/);
});

test("a chat handoff requires pickup and completion on its own paired device", () => {
  const c = computerSessions({ configured: () => true }),
    a = c.pair("desktop"),
    b = c.pair("browser");
  assert.equal(
    c.offer(a.id, "r1", "Use the test form").status,
    "waiting_for_owner",
  );
  assert.throws(() => c.handoff(b.token), /NO_PENDING_TASK/);
  assert.equal(c.handoff(a.token).status, "accepted_by_owner");
  assert.throws(() => c.handoff(a.token, "r2"), /TASK_CHANGED/);
  assert.throws(() => c.offer(a.id, "r2", "Other task"), /DEVICE_HAS_TASK/);
  assert.equal(c.handoff(a.token, "r1").status, "owner_finished");
  assert.equal(c.paired()[0].handoff.run, "r1");
});
