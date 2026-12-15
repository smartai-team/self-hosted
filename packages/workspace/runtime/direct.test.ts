import test from "node:test";
import assert from "node:assert/strict";
import { catalog } from "./catalog.js";
import { availableModels } from "./direct.js";
import { createRuntimeRouter } from "./engines.js";
const providers: Record<string, string[]> = {
  openrouter: ["OPENROUTER_API_KEY", "openrouter.ai"],
  google: ["GEMINI_API_KEY", "generativelanguage.googleapis.com"],
  anthropic: ["ANTHROPIC_API_KEY", "api.anthropic.com"],
  openai: ["OPENAI_API_KEY", "api.openai.com"],
  moonshot: ["MOONSHOT_API_KEY", "api.moonshot.ai"],
  xai: ["XAI_API_KEY", "api.x.ai"],
  zai: ["ZAI_API_KEY", "api.z.ai"],
};
const base = { agent: "main", session: "qa", prompt: "calculate" };
for (const modelId of catalog)
  test(
    "direct tool round trip with simulated provider " + modelId,
    async () => {
      const family = modelId.split("/", 1)[0];
      const name = modelId.slice(family.length + 1);
      const [credential, host] = providers[family];
      let requests = 0,
        calls = 0;
      const router = createRuntimeRouter(
        { [credential]: "local-fixture" },
        async (url, init) => {
          assert.equal(new URL(String(url)).hostname, host);
          assert.equal(init?.redirect, "error");
          const headers = new Headers(init?.headers);
          assert.equal(
            headers.get(family === "anthropic" ? "x-api-key" : "authorization"),
            family === "anthropic" ? "local-fixture" : "Bearer local-fixture",
          );
          const body = JSON.parse(String(init?.body));
          assert.equal(body.model, name);
          const again = ++requests === 2;
          if (again)
            assert.match(
              JSON.stringify(body.messages ?? body.input),
              /result-42/,
            );
          if (family === "anthropic")
            return Response.json({
              stop_reason: again ? "end_turn" : "tool_use",
              content: [
                again
                  ? { type: "text", text: "answered" }
                  : {
                      type: "tool_use",
                      id: "call",
                      name: "read_test",
                      input: {},
                    },
              ],
            });
          if (family === "openai")
            return Response.json({
              status: "completed",
              output: [
                again
                  ? {
                      type: "message",
                      role: "assistant",
                      content: [{ type: "output_text", text: "answered" }],
                    }
                  : {
                      type: "function_call",
                      call_id: "call",
                      name: "read_test",
                      arguments: "{}",
                    },
              ],
            });
          return Response.json({
            choices: [
              {
                finish_reason: again ? "stop" : "tool_calls",
                message: again
                  ? { role: "assistant", content: "answered" }
                  : {
                      role: "assistant",
                      tool_calls: [
                        {
                          type: "function",
                          id: "call",
                          function: { name: "read_test", arguments: "{}" },
                        },
                      ],
                    },
              },
            ],
          });
        },
      );
      assert.equal(router.configured("openclaw"), false);
      const result = await router.run("lightweight", {
        ...base,
        modelId,
        toolkit: {
          definitions: [
            {
              type: "function",
              name: "read_test",
              description: "test",
              parameters: { type: "object", properties: {} },
            },
          ],
          async invoke(name) {
            assert.equal(name, "read_test");
            calls++;
            return "result-42";
          },
        },
      });
      assert.equal(result, "answered");
      assert.equal(requests, 2);
      assert.equal(calls, 1);
    },
  );
test("missing credentials and arbitrary routes fail closed without switching providers", async () => {
  const env = { OPENAI_API_KEY: "fixture" };
  assert.ok(
    availableModels(env).models.every(
      (m) => m.configured === m.id.startsWith("openai/"),
    ),
  );
  const router = createRuntimeRouter(env, async () =>
    assert.fail("Unexpected provider request"),
  );
  for (const modelId of [
    "https://example.invalid",
    "anthropic/claude-sonnet-5-5",
    "constructor/test",
  ])
    await assert.rejects(
      router.run("lightweight", { ...base, modelId }),
      /RUNTIME_NOT_CONFIGURED/,
    );
});
