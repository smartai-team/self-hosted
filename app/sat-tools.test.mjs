import test from "node:test";
import assert from "node:assert/strict";
import {
  mkdtempSync,
  mkdirSync,
  writeFileSync,
  symlinkSync,
  linkSync,
  rmSync,
} from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { openWorkspace } from "./store.mjs";
import { createSatTools } from "./sat-tools.mjs";
test("workspace tools load mixed-case owner guidance, browse and search text, and isolate private state", async () => {
  const dir = mkdtempSync(join(tmpdir(), "sat-tools-")),
    root = join(dir, "shared");
  mkdirSync(root);
  mkdirSync(join(root, "briefs"));
  const ws = openWorkspace(join(dir, "db"));
  try {
    writeFileSync(join(root, "soul.md"), "violet voice");
    writeFileSync(join(root, "Agent.md"), "use evidence");
    writeFileSync(
      join(root, "briefs", "launch.md"),
      "Example blue marker, end.",
    );
    writeFileSync(join(dir, "private.md"), "private");
    symlinkSync(dir, join(root, "outside"));
    linkSync(join(dir, "private.md"), join(root, "linked.md"));
    ws.select("lightweight", 0);
    const run = ws.admit(
      "00000000-0000-4000-8000-000000000001",
      "chat",
      "brief",
    ).run;
    const { instructions, toolkit } = await createSatTools(
      ws,
      run,
      root,
      undefined,
      new AbortController().signal,
    );
    assert.match(instructions, /violet voice/);
    assert.match(instructions, /use evidence/);
    const call = toolkit.invoke;
    const listed = await call("list_workspace_files", { path: ".", offset: 0 });
    assert.ok(listed.entries.some((e) => e.name === "briefs"));
    for (const path of [
      "../private.md",
      "outside/private.md",
      "linked.md",
      ".env",
    ])
      await assert.rejects(call("read_workspace_file", { path, offset: 0 }));
    assert.equal(
      (
        await call("search_workspace_file", {
          path: "briefs/launch.md",
          query: "marker",
          offset: 0,
        })
      ).matches[0].offset,
      13,
    );
    await assert.rejects(
      call("sat_start_run", { feature: "build", brief: "x" }),
      /UNKNOWN_TOOL/,
    );
    assert.equal(
      (await call("sat_read_run", { id: run.id, offset: 0 })).status,
      "running",
    );
    ws.select("hermes", 1);
    const child = ws.admitChild(run.id, "build", "site", "child");
    assert.equal(child.run.runtime, "lightweight");
    assert.equal(
      ws.admitChild(run.id, "build", "site", "duplicate").added,
      false,
    );
    assert.throws(
      () => ws.admitChild(run.id, "build", "other", "second"),
      /FEATURE_ALREADY_STARTED/,
    );
    assert.throws(
      () => ws.admitChild("child", "factory", "recursion", "third"),
      /PARENT_RUN_INACTIVE/,
    );
  } finally {
    ws.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
