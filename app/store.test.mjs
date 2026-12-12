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
