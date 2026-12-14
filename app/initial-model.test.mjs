import test from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { initialModel } from "./server.mjs";
import { openWorkspace } from "./store.mjs";

test("a configured model boots directly without choosing an unrequested provider", () => {
  const env = { OPENAI_API_KEY: "fixture" };
  assert.equal(initialModel(env), "openai/gpt-4.1-mini");
  assert.equal(initialModel({ ...env, SAT_LIGHTWEIGHT_MODEL: "test-model" }), "openai/test-model");
  assert.equal(initialModel({ ...env, SAT_LIGHTWEIGHT_MODEL: "anthropic/claude-sonnet-5-5" }), null);
  assert.equal(initialModel({ ...env, SAT_LIGHTWEIGHT_MODEL: "invalid/url/model" }), null);
  assert.equal(initialModel({ OPENAI_API_KEY: "  " }), null);
  const alternatives = { ANTHROPIC_API_KEY: "a", GEMINI_API_KEY: "g" };
  assert.equal(initialModel(alternatives), null);
  assert.equal(initialModel({ ...alternatives, SAT_LIGHTWEIGHT_MODEL: "anthropic/claude-sonnet-5-5" }), "anthropic/claude-sonnet-5-5");
});

test("fresh setup seeds the configured model once and preserves all saved choices", () => {
  for (const next of [null, "lightweight", "hermes", "openclaw"]) {
    const dir = mkdtempSync(join(tmpdir(), "sat-initial-"));
    const initial = next ? "openai/gpt-4.1-mini" : null;
    let ws = openWorkspace(dir, initial);
    try {
      assert.deepEqual({ ...ws.settings() }, { runtime: initial ? "lightweight" : null, revision: 0, modelId: initial });
      if (next) assert.ok(ws.select(next, 0, next === "lightweight" ? "openai/custom" : null));
      const saved = ws.settings();
      ws.close();
      ws = openWorkspace(dir, "anthropic/claude-sonnet-5-5");
      assert.deepEqual(ws.settings(), saved);
    } finally {
      ws.close();
      rmSync(dir, { recursive: true, force: true });
    }
  }
});
