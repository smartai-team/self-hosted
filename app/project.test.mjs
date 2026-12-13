import test from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { openWorkspace } from "./store.mjs";
import { createSatTools } from "./sat-tools.mjs";
import { executeSandbox } from "./sandbox.mjs";
import { project } from "./project.mjs";

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), "sat-offline-"));
  const ws = openWorkspace(root);
  t.after(async () => {
    ws.close();
    await rm(root, { recursive: true, force: true });
  });
  return { root, ws };
}
for (const runtime of ["lightweight", "hermes", "openclaw"])
  test(
    runtime + " tools require explicit access and execute real isolated tests",
    async (t) => {
      const { ws, root } = await fixture(t);
      ws.select(runtime, 0);
      const { run } = ws.admit(randomUUID(), "chat", "Run my code");
      const signal = new AbortController().signal;
      const tools = async (grants) =>
        (
          await createSatTools(
            ws,
            run,
            root,
            () => {},
            signal,
            undefined,
            grants,
          )
        ).toolkit;
      const restricted = await tools({});
      await assert.rejects(
        restricted.invoke("sat_run_code", {}),
        /UNKNOWN_TOOL/,
      );
      const { invoke } = await tools({ project: true, packages: root });
      const file = { path: "memory/goal.md", text: "Research", revision: 0 };
      const saved = await invoke("sat_save_file", file);
      await assert.rejects(invoke("sat_save_file", file), /REVISION_CHANGED/);
      assert.equal(project(ws.db).get(file.path).revision, saved.revision);
      await assert.rejects(
        invoke("sat_save_file", { ...file, path: "../invalid" }),
      );
      await writeFile(join(root, "arithmetic.py"), "def twice(n): return n*2");
      await invoke("sat_install_module", { name: "arithmetic", revision: 0 });
      const result = await invoke("sat_run_code", {
        language: "python",
        code: 'import arithmetic,os\nassert arithmetic.twice(21)==42\nassert open("/project/memory/goal.md").read()=="Research"\nassert not os.environ\nprint("tests passed")',
        files: ["arithmetic.py", file.path],
      });
      assert.equal(result.exitCode, 0, result.stderr);
      assert.equal(result.stdout.trim(), "tests passed");
      assert.equal(
        ws.db
          .prepare(
            "SELECT count(*) AS n FROM tool_history WHERE tool='sat_run_code' AND status='complete'",
          )
          .get().n,
        1,
      );
    },
  );
test("QuickJS, virtual shell, failed test reporting, cancellation and disposable writes", async () => {
  const run = (language, code, signal) =>
    executeSandbox({ language, code, files: [] }, signal);
  assert.equal(
    (
      await run("javascript", "console.log(6*7, typeof process, typeof fetch)")
    ).stdout.trim(),
    "42 undefined undefined",
  );
  assert.equal(
    (await run("shell", "printf 'b\\na\\n' | sort")).stdout,
    "a\nb\n",
  );
  assert.notEqual((await run("python", "assert False")).exitCode, 0);
  const controller = new AbortController();
  const pending = run("python", "while True: pass", controller.signal);
  setTimeout(() => controller.abort(), 180);
  await assert.rejects(pending, /RUN_INTERRUPTED/);
  assert.equal((await run("python", "print(123)")).stdout.trim(), "123");
});
test("a child retains the admitted model after a switch", async (t) => {
  const { ws } = await fixture(t);
  ws.select("lightweight", 0, "google/gemini-3.1-pro-preview");
  const { run } = ws.admit(randomUUID(), "chat", "build");
  ws.select("lightweight", 1, "openai/gpt-6-sol");
  assert.equal(
    ws.admitChild(run.id, "build", "site", randomUUID()).run.modelId,
    "google/gemini-3.1-pro-preview",
  );
  assert.equal(ws.settings().modelId, "openai/gpt-6-sol");
});
