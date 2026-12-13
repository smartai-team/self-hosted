// Isolated paid integration check. Does not mount the owner's files or expose real tools outside the temporary project.
import { mkdtemp, rm, mkdir } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import assert from "node:assert/strict";
import { openWorkspace } from "../app/store.mjs";
import { execute } from "../app/actions.mjs";
import { project } from "../app/project.mjs";
import { chatMemory } from "../app/chat-memory.mjs";
import { createRuntimeRouter } from "../dist/runtime/engines.js";
if (process.argv[2] !== "--live" || !process.env.OPENAI_API_KEY)
  throw Error("Requires --live and an OpenAI key");
const root = await mkdtemp(join(tmpdir(), "sat-qa-project-"));
const shared = join(root, "files");
await mkdir(shared);
const ws = openWorkspace(join(root, "data"));
let rounds = 0,
  input = 0,
  output = 0;
const model = "openai/gpt-6-luna";
const router = createRuntimeRouter(
  { OPENAI_API_KEY: process.env.OPENAI_API_KEY },
  async (url, init) => {
    assert.equal(String(url), "https://api.openai.com/v1/responses");
    if (++rounds > 12) throw Error("TURN_LIMIT");
    const body = JSON.parse(init.body);
    body.max_output_tokens = 768;
    const res = await fetch(url, {
      ...init,
      redirect: "error",
      body: JSON.stringify(body),
    });
    if (res.ok) {
      const { usage } = await res.clone().json();
      input += usage.input_tokens;
      output += usage.output_tokens;
    }
    return res;
  },
);
try {
  ws.select("lightweight", 0, model);
  const store = project(ws.db),
    memory = chatMemory(ws.db);
  const change = (change) =>
    memory.change(model, {
      model,
      revision: memory.read(model).revision,
      change,
    });
  change({ action: "mode", mode: "manual" });
  change({
    action: "document",
    markdown: "# Decisions\n- Orchard release checks use amber.",
  });
  change({ action: "enableDocument", enabled: true });
  const path = "report.py";
  store.change(
    { path, revision: 0, text: "def total(values):\n    return 0\n" },
    "owner",
  );
  async function chat(prompt, edit) {
    const { run } = ws.admit(randomUUID(), "chat", prompt);
    const recall = memory.prepare(run, {
      model,
      revision: memory.read(model).revision,
      suggest: !edit,
    });
    const { text } = await execute(
      ws,
      run,
      router,
      { SAT_AGENT_WORKSPACE: shared },
      AbortSignal.timeout(75000),
      undefined,
      undefined,
      { project: edit, recall },
    );
    ws.db
      .prepare("UPDATE runs SET result=?,status='complete' WHERE id=?")
      .run(text, run.id);
    recall.learn();
    if (edit)
      assert(
        ws.get(run.id).result.includes("exit 0 · current at test time"),
        "Missing successful sandbox receipt",
      );
    return ws.db
      .prepare(
        "SELECT tool FROM tool_history WHERE run=? AND status='complete'",
      )
      .all(run.id)
      .map((r) => r.tool);
  }
  const steps = await chat(
    "Read lines 1-2 of report.py via sat_read_lines. Use sat_apply_patch to replace only return 0 with return sum(values). Verify in sat_verify_project with Python and the updated file revision using: from report import total; assert total([41,1])==42; print(42). Report the number.",
    true,
  );
  assert.equal(
    store.get(path).text,
    "def total(values):\n    return sum(values)\n",
  );
  for (const name of [
    "sat_read_lines",
    "sat_apply_patch",
    "sat_verify_project",
  ])
    assert(steps.includes(name));
  console.log(
    "LIVE_PROJECT exact scoped patch and sandbox tool invocation passed",
  );
  const review = await chat(
    "Search MEMORY.md with sat_read_memory for Orchard. Propose replacing the Orchard release checks color with emerald. Keep the existing decision wording and change only amber to emerald.",
    false,
  );
  assert(
    review.includes("sat_read_memory") && review.includes("sat_propose_memory"),
  );
  const old = memory.read(model).document;
  assert(
    old.markdown.includes("amber") &&
      old.proposal?.replacement.includes("emerald"),
  );
  const updated = change({ action: "reviewDocument", accept: true });
  assert(
    updated.document.markdown.includes("emerald") &&
      !updated.document.markdown.includes("amber"),
  );
  console.log("LIVE_PROJECT retrieved and reviewed a real model suggestion");
} finally {
  console.log("LIVE_PROJECT_USAGE", JSON.stringify({ rounds, input, output }));
  ws.close();
  await rm(root, { recursive: true, force: true });
}
