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

test("only a paired desktop reviewed image can receive an in-bounds visual click", async () => {
  const jpeg = Buffer.from([255, 216, 255, 224, 255, 217]).toString("base64");
  let count = 0;
  const c = computerSessions({
    configured: () => true,
    run: async (_id, turn) => {
      count++;
      assert.equal(turn.reviewedWindowJpeg, jpeg);
      assert.ok(!turn.prompt.includes(jpeg));
      return '{"kind":"click","x":550,"y":250}';
    },
  });
  const desktop = c.pair("desktop"),
    browser = c.pair("browser");
  const observation = {
    ...body,
    surface: "desktop",
    elements: [],
    reviewedWindowJpeg: jpeg,
  };
  await assert.rejects(
    c.next(browser.token, { ...observation, surface: "browser" }),
    /INVALID_OBSERVATION/,
  );
  await assert.rejects(
    c.next(desktop.token, { ...observation, reviewedWindowJpeg: "/9j/AAAA" }),
    /INVALID_OBSERVATION/,
  );
  assert.equal(count, 0);
  const proposal = await c.next(desktop.token, observation);
  assert.equal(proposal.action.kind, "click");
  assert.throws(() => c.consume(desktop.token, "unreviewed"), /PROPOSAL_STALE/);
  assert.ok(c.consume(desktop.token, proposal.id).ok);
});
test("a coordinate click is rejected on a semantic-only turn", async () => {
  const c = computerSessions({
    configured: () => true,
    run: async () => '{"kind":"click","x":4,"y":5}',
  });
  await assert.rejects(
    c.next(c.pair("browser").token, body),
    /INVALID_PROPOSAL/,
  );
});

test("approvals expire after 90 seconds, exclude done and avoid retaining field text", async () => {
  let now = 0;
  let action = { kind: "write", target: 0, text: "Transient test data" };
  const c = computerSessions(
    {
      configured: () => true,
      run: async () => JSON.stringify(action),
    },
    () => now,
  );
  const { token } = c.pair("browser");
  const first = await c.next(token, {
    ...body,
    elements: [{ ...body.elements[0], press: false, write: true }],
  });
  assert.equal(first.remaining, 29);
  assert.equal(c.list()[0].remaining, 29);
  assert.doesNotMatch(
    JSON.stringify(c.authorize(token)),
    /Transient test data/,
  );
  now += 90_000;
  assert.throws(() => c.consume(token, first.id), /PROPOSAL_STALE/);
  action = { kind: "done", message: "Owner input needed" };
  const stopped = await c.next(token, body);
  assert.throws(() => c.consume(token, stopped.id), /PROPOSAL_STALE/);
});

test("a changed handoff invalidates pending and in-flight approvals", async () => {
  let respond;
  const c = computerSessions({
    configured: () => true,
    run: () =>
      new Promise((resolve) => {
        respond = resolve;
      }),
  });
  const { id, token } = c.pair("desktop");
  const plan = () => c.next(token, { ...body, surface: "desktop" });
  const first = plan();
  assert.equal(c.list()[0].busy, true);
  c.offer(id, "run-1", "Private task");
  respond('{"kind":"press","target":0}');
  await assert.rejects(first, /TASK_CHANGED/);
  c.handoff(token);
  const second = plan();
  respond('{"kind":"press","target":0}');
  const action = await second;
  c.handoff(token, "run-1");
  assert.equal(c.list()[0].busy, false);
  assert.equal(c.list()[0].handoff, "owner_finished");
  assert.doesNotMatch(JSON.stringify(c.list()), /Private task/);
  assert.throws(() => c.consume(token, action.id), /PROPOSAL_STALE/);
});

test("only opted-in browser observations with another request left permit fixed scroll", async () => {
  let action = { kind: "scroll" };
  const turns = [];
  const c = computerSessions({
    configured: () => true,
    run: async (_, turn) => {
      turns.push(turn);
      return JSON.stringify(action);
    },
  });
  const { token } = c.pair("browser");
  const search = { ...body, scrollsLeft: 3 };
  await assert.rejects(c.next(token, body), /INVALID_PROPOSAL/);
  await assert.rejects(
    c.next(token, { ...body, scrollsLeft: 4 }),
    /INVALID_OBSERVATION/,
  );
  await assert.rejects(
    c.next(c.pair("desktop").token, { ...search, surface: "desktop" }),
    /INVALID_OBSERVATION/,
  );
  const proposal = await c.next(token, search);
  assert.match(turns.at(-1).instructions, /"kind":"scroll"/);
  assert.ok(c.consume(token, proposal.id).ok);
  assert.throws(() => c.consume(token, proposal.id), /PROPOSAL_STALE/);
  action = { kind: "scroll", target: 0 };
  await assert.rejects(c.next(token, search), /INVALID_PROPOSAL/);
  action = { kind: "scroll" };
  c.authorize(token).remaining = 1;
  await assert.rejects(c.next(token, search), /INVALID_PROPOSAL/);
  assert.doesNotMatch(turns.at(-1).instructions, /"kind":"scroll"/);
  assert.equal(JSON.parse(turns.at(-1).prompt).scrollsLeft, undefined);
});
