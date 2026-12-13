// Run only with explicit consent. Synthetic data, disposable storage, no access to operator files.
import { mkdtemp, mkdir, writeFile, rm } from "node:fs/promises";
import { randomBytes, randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { catalog } from "../dist/runtime/catalog.js";
import { resolveDirect } from "../dist/runtime/direct.js";
import { createRuntimeRouter } from "../dist/runtime/engines.js";
import { openWorkspace } from "../app/store.mjs";
import { execute } from "../app/actions.mjs";
const allow = process.argv.includes("--live");
const selection = process.argv.slice(2).filter((x) => x !== "--live");
if (selection.some((x) => !catalog.includes(x)))
  throw Error("Unknown catalog entry");
const results = [];
async function check(modelId) {
  const row = {
    modelId,
    requests: 0,
    inputTokens: 0,
    outputTokens: 0,
    usageKnown: true,
  };
  let target;
  try {
    target = resolveDirect(process.env, modelId);
  } catch {
    return { modelId, status: "key_missing" };
  }
  if (!allow) return { modelId, status: "configured_dry_run" };
  const dir = await mkdtemp(join(tmpdir(), "sat-provider-"));
  const files = join(dir, "files");
  await mkdir(files);
  const workspace = openWorkspace(join(dir, "data"));
  const start = performance.now();
  try {
    const marker = randomBytes(6).toString("hex");
    await writeFile(join(files, "qa.txt"), "verification " + marker);
    const router = createRuntimeRouter(process.env, async (url, init) => {
      if (String(url) !== target.url || row.requests >= 2)
        throw Error("QA_REQUEST_LIMIT");
      const body = JSON.parse(init.body);
      if (body.model !== target.model) throw Error("QA_WRONG_MODEL");
      row.requests++;
      // Cap this evaluation only. Never retry or fall back to another provider.
      if (target.provider === "openai") body.max_output_tokens = 512;
      else body.max_tokens = 512;
      const response = await fetch(url, {
        ...init,
        redirect: "error",
        body: JSON.stringify(body),
      });
      row.http = response.status;
      if (response.ok) {
        const data = await response.clone().json();
        const a = data.usage?.input_tokens ?? data.usage?.prompt_tokens,
          b = data.usage?.output_tokens ?? data.usage?.completion_tokens;
        if (Number.isSafeInteger(a) && Number.isSafeInteger(b)) {
          row.inputTokens += a;
          row.outputTokens += b;
        } else row.usageKnown = false;
      } else row.usageKnown = false;
      return response;
    });
    workspace.select("lightweight", 0, modelId);
    const { run } = workspace.admit(
      randomUUID(),
      "chat",
      "Use read_workspace_file with path qa.txt and offset 0 exactly once. Return only the verification value from that file.",
    );
    const answer = await execute(
      workspace,
      run,
      router,
      { SAT_AGENT_WORKSPACE: files },
      AbortSignal.timeout(45000),
    );
    workspace.db
      .prepare("UPDATE runs SET status='complete',result=? WHERE id=?")
      .run(answer.text, run.id);
    const history = workspace.db
      .prepare("SELECT tool,status FROM tool_history WHERE run=?")
      .all(run.id);
    row.read =
      history.length === 1 &&
      history[0].tool === "read_workspace_file" &&
      history[0].status === "complete";
    row.persisted = workspace.get(run.id)?.result?.trim() === marker;
    row.status = row.read && row.persisted ? "passed" : "mismatch";
  } catch (e) {
    row.status =
      /^(RUNTIME_HTTP_\d+|QA_REQUEST_LIMIT|QA_WRONG_MODEL|RUNTIME_EMPTY_REPLY|RUNTIME_RESULT_UNCONFIRMED)$/.test(
        e.message,
      )
        ? e.message
        : e.name === "TimeoutError"
          ? "timeout"
          : "unconfirmed";
    row.usageKnown = false;
  } finally {
    row.elapsedMs = Math.round(performance.now() - start);
    workspace.close();
    await rm(dir, { recursive: true, force: true });
  }
  return row;
}
for (const id of catalog.filter(
  (x) => !selection.length || selection.includes(x),
)) {
  const result = await check(id);
  results.push(result);
  console.log("SAT_QUALIFICATION " + JSON.stringify(result));
}
if (allow && results.some((r) => r.status !== "passed")) process.exitCode = 1;
