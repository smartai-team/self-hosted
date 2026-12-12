import assert from "node:assert/strict";
import test from "node:test";
import { createRuntimeRouter } from "./engines.js";
const configuration = {
  OPENAI_API_KEY: "provider-fixture",
  HERMES_BASE_URL: "http://hermes.internal",
  HERMES_API_KEY: "hermes-fixture",
  OPENCLAW_BASE_URL: "http://openclaw.internal",
  OPENCLAW_GATEWAY_TOKEN: "claw-fixture",
};
for (const [runtime, host, key] of [
  ["lightweight", "api.openai.com", "provider-fixture"],
  ["openclaw", "openclaw.internal", "claw-fixture"],
  ["hermes", "hermes.internal", "hermes-fixture"],
] as const) {
  test(
    runtime +
      " uses only its configured endpoint and transmits typed conversation history",
    async () => {
      const router = createRuntimeRouter(configuration, async (url, init) => {
        assert.equal(new URL(String(url)).hostname, host);
        assert.equal(
          new Headers(init?.headers).get("authorization"),
          "Bearer " + key,
        );
        assert.equal(init?.redirect, "error");
        const body = JSON.parse(String(init?.body));
        assert.deepEqual(
          body.input.map((i: { type: string }) => i.type),
          ["message", "message"],
        );
        if (runtime === "lightweight") assert.equal(body.store, false);
        return Response.json({
          status: "completed",
          output: [
            {
              type: "message",
              role: "assistant",
              content: [{ type: "output_text", text: "reply" }],
            },
          ],
        });
      });
      assert.equal(
        await router.run(runtime, {
          agent: "main",
          session: "1",
          prompt: "hi",
          history: [{ role: "assistant", content: "hello" }],
        }),
        "reply",
      );
    },
  );
}
test("a rejected provider response is never retried on a different runtime", async () => {
  let count = 0;
  const router = createRuntimeRouter(configuration, async () => {
    count++;
    return new Response(null, { status: 401 });
  });
  await assert.rejects(
    router.run("hermes", { agent: "main", session: "1", prompt: "hi" }),
    /RUNTIME_HTTP_401/,
  );
  assert.equal(count, 1);
});
