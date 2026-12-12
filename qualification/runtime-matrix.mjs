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
const goal = "Return a brief containing the words 'cobalt proof'.";
const steps = [
  {
    name: "Draft",
    agent: "writer",
    instructions: "Write one sentence containing cobalt proof.",
  },
  {
    name: "Review",
    agent: "editor",
    instructions:
      "Check the previous draft and preserve the words cobalt proof.",
  },
];
const defs = [
  { kind: "workflow", name: "Review brief", steps },
  { kind: "factory", name: "Custom brief factory", steps },
  {
    kind: "delegation",
    name: "Delegate brief",
    agent: "writer",
    instructions: "Prepare a one-sentence brief containing cobalt proof.",
  },
  { kind: "skill", name: "Proof", skill: "proof" },
  {
    kind: "pulse",
    name: "Check work",
    instructions: "Name the open task from the supplied workspace snapshot.",
  },
];
const save = (value) =>
  api("/api/operations/save", { id: randomUUID(), revision: 0, value });
await save({
  kind: "task",
  name: "Verify cobalt proof",
  body: "Operator acceptance task",
  status: "open",
});
const entries = [];
for (const def of defs) entries.push(await save(def));
const only = process.argv[2];
if (
  only &&
  !/^(lightweight|hermes|openclaw):(workflow|factory|delegation|skill|pulse)$/.test(
    only,
  )
)
  throw Error("INVALID_CASE_FILTER");
const outcomes = [];
async function check(runtime, capability, work) {
  let id;
  try {
    const result = await work((value) => (id = value));
    outcomes.push({ runtime, capability, status: "passed", id, ...result });
  } catch (error) {
    const code = /^[A-Z_0-9]+$/.test(error.message)
      ? error.message
      : "ACCEPTANCE_FAILED";
    outcomes.push({ runtime, capability, status: "failed", id, code });
  }
  console.log(JSON.stringify(outcomes.at(-1)));
}
for (const runtime of ["lightweight", "hermes", "openclaw"]) {
  if (only && !only.startsWith(runtime + ":")) continue;
  state = await api("/api/runtime", { runtime, revision: state.revision });
  for (const entry of entries.filter(
    (entry) => !only || only === runtime + ":" + entry.kind,
  ))
    await check(runtime, entry.kind, async (record) => {
      const id = randomUUID();
      record(id);
      await api("/api/operations/run", {
        id,
        operation: entry.id,
        brief:
          entry.kind === "skill"
            ? "Apply your skill and output only the marker."
            : goal,
      });
      const run = await finish(id);
      assert.equal(run.runtime, runtime);
      assert.equal(run.operation.id, entry.id);
      if (entry.kind === "skill")
        assert.match(run.result, /violet lighthouse/i);
      else assert.match(run.result, /cobalt proof/i);
      if (entry.kind === "factory")
        assert.match(run.result, /Draft[\s\S]*Review/);
      if (entry.kind === "delegation") {
        const rows = (await api("/api/workspace")).runs;
        for (const child of rows.filter(
          (r) => r.feature === "agent" && r.runtime === runtime,
        )) {
          const saved = await finish(child.id);
          if (saved.operation?.parent === id) return { child: child.id };
        }
        assert.fail("Missing named subagent result");
      }
      return {};
    });
}
if (outcomes.some((o) => o.status !== "passed")) process.exitCode = 1;
