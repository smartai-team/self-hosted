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

test("project patch is atomic across revisions, ambiguity, protected notes and new files", async t => {
  const { ws, root } = await fixture(t);
  ws.select("lightweight", 0);
  const { run } = ws.admit(randomUUID(), "chat", "Fix the tests");
  const tools = async project => (await createSatTools(ws, run, root, undefined,
    new AbortController().signal, undefined, { project })).toolkit;
  const restricted = await tools(false);
  for (const name of ["sat_search_project", "sat_read_lines", "sat_apply_patch", "sat_verify_project"])
    await assert.rejects(restricted.invoke(name, {}), /UNKNOWN_TOOL/);
  const { invoke } = await tools(true);
  const store = project(ws.db);
  const input = store.change({ path:"src/calc.py", revision:0, text:"def double(n):\n    return n * 3" }, "owner");
  const testFile = store.change({ path:"checks.py", revision:0, text:"from src.calc import double\nassert double(2) == 6" }, "owner");
  const patch = files => invoke("sat_apply_patch", {files});
  const edit = (ref,before,after) => ({ ...ref, edits:[{before,after}] });
  const fix = edit(input,"n * 3","n * 2");
  const check = edit(testFile,"== 6","== 4");
  const secret = { path:"Sub/Memory.md", revision:0 };
  await assert.rejects(invoke("sat_save_file", { ...secret, text:"note" }), /RESERVED_MEMORY_FILE/);
  await assert.rejects(patch([fix, edit(secret,"","note")]), /RESERVED_MEMORY_FILE/);
  await assert.rejects(patch([fix, { ...check, revision:1 }]), /REVISION_CHANGED/);
  await assert.rejects(patch([fix, fix]), /DUPLICATE_PATH/);
  await assert.rejects(patch([fix, edit(testFile,"double","triple")]), /EDIT_AMBIGUOUS/);
  assert.equal(store.get(input.path).revision,input.revision);
  assert.equal(ws.db.prepare("SELECT count(*) AS n FROM project_changes").get().n,2);
  const found = await invoke("sat_search_project",{ query:"double", pathPrefix:"src/", startFile:0, startLine:1 });
  assert.equal(found.matches.length,1);
  assert.equal(found.matches[0].revision,input.revision);
  const lines = await invoke("sat_read_lines",{ path:input.path, startLine:2,endLine:2 });
  assert.equal(lines.text,"    return n * 3");
  const { changes } = await patch([fix, check, edit({ path:"src/__init__.py",revision:0 },"","# package")]);
  await assert.rejects(patch([fix,check]),/REVISION_CHANGED/);
  const verify = files => invoke("sat_verify_project", {files, language:"python",code:"import checks"});
  await assert.rejects(verify([input]),/REVISION_CHANGED/);
  const result = await verify(changes);
  assert.equal(result.exitCode,0,result.stderr);
  assert.equal(result.current,true);
  const pending = verify(changes);
  store.change({ ...changes[0],text:"changed" },"owner");
  assert.equal((await pending).current,false);
});

test("Build preview requires exact revisions, rejects stale results and respects project access", async t => {
  const { ws, root } = await fixture(t);
  ws.select("lightweight", 0);
  const { run } = ws.admit(randomUUID(), "build", "Prepare the static page");
  const tools = project => createSatTools(ws, run, root, undefined,
    new AbortController().signal, undefined, { project });
  await assert.rejects((await tools(false)).toolkit.invoke("sat_prepare_preview",{}), /UNKNOWN_TOOL/);
  const { toolkit, projectPreview } = await tools(true);
  assert.throws(projectPreview, /BUILD_PREVIEW_REQUIRED/);
  const save = (path,text) => toolkit.invoke("sat_save_file",{path,text,revision:0});
  const html = await save("page.html","<html><head></head><body>Hello</body></html>");
  const style = await save("blue.css","body {color: blue}");
  const args = {html,styles:[style]};
  await toolkit.invoke("sat_prepare_preview",args);
  assert.match(projectPreview(), /<style>body \{color: blue\}<\/style>/);
  project(ws.db).change({...style,text:"body {color: red}"},"owner");
  assert.throws(projectPreview,/REVISION_CHANGED/);
  await assert.rejects(toolkit.invoke("sat_prepare_preview",args),/REVISION_CHANGED/);
  assert.throws(projectPreview,/BUILD_PREVIEW_REQUIRED/);
});
