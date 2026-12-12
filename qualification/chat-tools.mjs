// Run against a freshly installed disposable workspace. Requests use its configured providers.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
const base = new URL(process.env.SAT_QUALIFICATION_URL);
assert.ok(
  base.protocol === "https:" ||
    (base.protocol === "http:" &&
      ["localhost", "127.0.0.1"].includes(base.hostname)),
);
assert.ok(process.env.SAT_OWNER_TOKEN);
const authorization =
  "Basic " +
  Buffer.from("owner:" + process.env.SAT_OWNER_TOKEN).toString("base64");
async function request(path, data) {
  const res = await fetch(new URL(path, base), {
    method: data ? "POST" : "GET",
    redirect: "error",
    headers: { authorization, "content-type": "application/json" },
    body: data && JSON.stringify(data),
    signal: AbortSignal.timeout(15000),
  });
  if (!res.ok) throw Error("HTTP_" + res.status);
  return res;
}
const api = async (path, body) => (await request(path, body)).json();
async function finish(id) {
  const deadline = Date.now() + 300000;
  do {
    const row = await api("/api/runs/" + id);
    if (row.status === "complete") return row;
    if (row.status !== "running") throw Error(row.error || "RUN_INCOMPLETE");
    await delay(700);
  } while (Date.now() < deadline);
  throw Error("QUALIFICATION_TIMEOUT");
}
let state = await api("/api/workspace");
assert.equal(state.runs.length, 0, "Requires an empty disposable workspace");
assert.equal((await api("/api/operations")).entries.length, 0);
// Mount a synthetic briefs/marker.txt with just "marker <random value>".
// Use a disposable, loopback-only workspace. Reviews become public locally.
assert.ok(["localhost", "127.0.0.1"].includes(base.hostname));
const marker = process.env.SAT_TEST_MARKER;
assert.ok(marker && /^[a-z0-9]{8,32}$/.test(marker));
const only = process.argv[2];
const runtimes = ["openclaw", "hermes", "lightweight"];
if (only) assert.ok(runtimes.includes(only));
const read = () => api("/api/operations");
const pulse = await api("/api/operations/save", {
  id: randomUUID(),
  revision: 0,
  value: {
    kind: "pulse",
    name: "Proof pulse",
    instructions: "Review open tasks.",
  },
});
for (const runtime of runtimes) {
  if (only && runtime !== only) continue;
  state = await api("/api/runtime", { runtime, revision: state.revision });
  let failed = false;
  async function chat(label, prompt, check) {
    const id = randomUUID();
    try {
      await api("/api/runs", {
        id,
        feature: "chat",
        prompt,
        allowActions: true,
      });
      const result = await finish(id);
      assert.equal(result.runtime, runtime);
      await check(result);
      console.log(JSON.stringify({ runtime, label, id, status: "passed" }));
    } catch (error) {
      console.log(
        JSON.stringify({
          runtime,
          label,
          id,
          status: "failed",
          error: /^[A-Z_0-9]+$/.test(error.message)
            ? error.message
            : "EVIDENCE_MISSING",
        }),
      );
      failed = true;
      process.exitCode = 1;
    }
  }
  const name = "Check " + runtime;
  await chat(
    "file-task",
    "Search briefs/marker.txt for the word marker and create an open task named " +
      name +
      ". Set its body to the exact code following marker, with no other text. Use workspace tools now.",
    async (result) => {
      const task = (await read()).entries.find((e) => e.name === name);
      if (!task) throw Error("TASK_NOT_CREATED");
      if (task.body !== marker) throw Error("FILE_RESULT_MISMATCH");
      assert.ok(
        task.status === "open" &&
          result.actions.some((a) => a.payload.id === task.id),
      );
    },
  );
  if (failed) continue;
  await chat(
    "edit-schedule",
    "Mark the task named " +
      name +
      " done. Then schedule the saved Proof pulse (ID " +
      pulse.id +
      ") every 90 minutes with brief Check " +
      runtime +
      ". Request approval.",
    async (result) => {
      const task = (await read()).entries.find((e) => e.name === name);
      assert.equal(task?.status, "done");
      const proposal = result.actions.find((a) => a.kind === "schedule");
      assert.ok(
        proposal?.payload.minutes === 90 &&
          proposal.payload.operation === pulse.id,
      );
      await api("/api/chat/review", { id: proposal.id, approve: true });
      const timer = (await read()).schedules.find((t) => t.id === proposal.id);
      assert.equal(timer?.minutes, 90);
      await api("/api/operations/unschedule", { id: timer.id });
    },
  );
  await chat(
    "draft-publish",
    "Create a new private text artifact titled Demo " +
      runtime +
      " with the exact text Hello SAT then request approval to publish that artifact publicly.",
    async (result) => {
      const proposal = result.actions.find((a) => a.kind === "publish");
      assert.ok(
        proposal?.payload.body === "Hello SAT" &&
          proposal.payload.name === "Demo " + runtime,
      );
      const url = new URL("/published/" + proposal.payload.operation, base);
      const guest = () => fetch(url, { redirect: "error" });
      assert.equal((await guest()).status, 404);
      await api("/api/chat/review", { id: proposal.id, approve: true });
      assert.equal(await (await guest()).text(), "Hello SAT");
    },
  );
}
