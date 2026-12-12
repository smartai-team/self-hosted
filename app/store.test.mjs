import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openWorkspace } from "./store.mjs";

test("settings persist and each run keeps its admission runtime across changes and restarts", () => {
  const dir = mkdtempSync(join(tmpdir(), "sat-store-"));
  let ws = openWorkspace(dir);
  try {
    assert.equal(ws.admit("early", "chat", "hi").added, 0);
    assert.ok(ws.select("lightweight", 0));
    assert.equal(
      ws.admit("first", "factory", "brief").run.runtime,
      "lightweight",
    );
    assert.ok(ws.select("hermes", 1));
    assert.equal(ws.select("openclaw", 1), false);
    assert.equal(ws.admit("first", "factory", "brief").added, 0);
    assert.equal(ws.get("first").runtime, "lightweight");
    assert.equal(ws.admit("second", "build", "site").run.runtime, "hermes");
    ws.close();
    ws = openWorkspace(dir);
    assert.equal(ws.settings().runtime, "hermes");
    assert.equal(ws.get("first").error, "INTERRUPTED_OUTCOME_UNKNOWN");
    assert.equal(ws.admit("first", "factory", "brief").added, 0);
  } finally {
    ws.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("restart replaces one eligible attempt once, against the reviewed runtime revision", () => {
  const dir = mkdtempSync(join(tmpdir(), "sat-restart-"));
  const ws = openWorkspace(dir);
  try {
    ws.select("lightweight", 0);
    for (const [id, feature] of [
      ["a", "factory"],
      ["b", "build"],
      ["c", "chat"],
      ["d", "imagine"],
    ])
      ws.admit(id, feature, "brief " + id);
    ws.db
      .prepare("UPDATE runs SET status='complete',result='saved' WHERE id='b'")
      .run();
    ws.select("hermes", 1);
    assert.throws(
      () => ws.restart("a", "early", "openclaw", 1),
      /SETTINGS_CHANGED/,
    );
    assert.throws(
      () => ws.restart("b", "unused", "hermes", 2),
      /RUN_NO_LONGER_ELIGIBLE/,
    );
    assert.throws(
      () => ws.restart("d", "unused", "hermes", 2),
      /RUN_NO_LONGER_ELIGIBLE/,
    );
    const { run } = ws.restart("a", "new", "hermes", 2);
    assert.equal(run.prompt, "brief a");
    assert.equal(run.runtime, "hermes");
    assert.equal(ws.get("a").status, "restarted");
    assert.equal(ws.get("a").replacement, "new");
    assert.equal(ws.restart("a", "retry", "hermes", 2).run.id, "new");
    assert.equal(ws.get("retry"), undefined);
    assert.equal(ws.get("b").result, "saved");
    assert.equal(ws.get("c").status, "running");
    assert.throws(
      () => ws.restart("a", "different", "openclaw", 3),
      /RUN_ALREADY_RESTARTED/,
    );
  } finally {
    ws.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test("Mac summaries survive reopen and can be retried without overwriting an existing run", () => {
  const dir = mkdtempSync(join(tmpdir(), "sat-mac-result-"));
  let ws = openWorkspace(dir);
  try {
    assert.equal(ws.saveMacResult("same", "Draft created"), true);
    assert.equal(ws.saveMacResult("same", "Draft created"), true);
    assert.equal(ws.saveMacResult("same", "Different"), false);
    ws.close();
    ws = openWorkspace(dir);
    assert.equal(ws.get("same").feature, "chat");
    assert.equal(ws.get("same").status, "complete");
    assert.equal(ws.get("same").result, "Draft created");
  } finally {
    ws.close();
    rmSync(dir, { recursive: true, force: true });
  }
});
