import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { randomUUID } from "node:crypto";
import { openWorkspace } from "./store.mjs";
import { execute } from "./actions.mjs";
import { createRuntimeRouter } from "../dist/runtime/engines.js";

for (const runtime of ["lightweight", "openclaw", "hermes"])
  test(
    runtime + " simulated chat calls actual sandbox and gets output",
    async (t) => {
      const dir = await mkdtemp(join(tmpdir(), "sat-roundtrip-"));
      const workspace = openWorkspace(dir);
      t.after(async () => {
        workspace.close();
        await rm(dir, { recursive: true, force: true });
      });
      workspace.select(runtime, 0);
      const { run } = workspace.admit(
        randomUUID(),
        "chat",
        "Run a JavaScript test",
      );
      const env = {
        SAT_AGENT_WORKSPACE: dir,
        OPENAI_API_KEY: "fixture",
        HERMES_BASE_URL: "https://hermes.invalid",
        HERMES_API_KEY: "fixture",
        OPENCLAW_BASE_URL: "https://claw.invalid",
        OPENCLAW_GATEWAY_TOKEN: "fixture",
      };
      let round = 0;
      const router = createRuntimeRouter(env, async (url, init) => {
        const body = JSON.parse(init.body);
        const message = (text) =>
          Response.json({
            status: "completed",
            output: [
              {
                type: "message",
                role: "assistant",
                content: [{ type: "output_text", text }],
              },
            ],
          });
        if (++round === 1) {
          const name = "sat_run_code",
            args = {
              language: "javascript",
              files: [],
              code: "console.log(51*3)",
            };
          if (runtime === "hermes") {
            const satCall = /"satCall":"([0-9a-f]+)"/.exec(
              body.instructions,
            )[1];
            return message(JSON.stringify({ satCall, name, args }));
          }
          assert.ok(body.tools.some((tool) => tool.name === name));
          return Response.json({
            status: "completed",
            output: [
              {
                type: "function_call",
                name,
                call_id: "test",
                arguments: JSON.stringify(args),
              },
            ],
          });
        }
        assert.match(JSON.stringify(body.input), /153/);
        return message("Result 153");
      });
      const result = await execute(
        workspace,
        run,
        router,
        env,
        new AbortController().signal,
        undefined,
        undefined,
        { project: true },
      );
      assert.equal(result.text, "Result 153");
      assert.equal(round, 2);
    },
  );
