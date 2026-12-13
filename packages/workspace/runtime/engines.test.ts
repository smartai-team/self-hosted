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

test("lightweight continues stateless tool calls using their actual results", async () => {
  const inputs: any[] = [];
  const router = createRuntimeRouter(configuration, async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    inputs.push(body);
    return Response.json({
      status: "completed",
      output:
        inputs.length === 1
          ? [
              {
                type: "function_call",
                name: "read_workspace_file",
                arguments: '{"path":"brief.md"}',
                call_id: "c1",
              },
            ]
          : [
              {
                type: "message",
                role: "assistant",
                content: [{ type: "output_text", text: "done" }],
              },
            ],
    });
  });
  const result = await router.run("lightweight", {
    agent: "main",
    session: "1",
    prompt: "read brief",
    toolkit: {
      definitions: [],
      async invoke(name, args) {
        assert.deepEqual(args, { path: "brief.md" });
        assert.equal(name, "read_workspace_file");
        return { text: "from workspace" };
      },
    },
  });
  assert.equal(result, "done");
  assert.equal(inputs.length, 2);
  assert.equal(inputs[1].input.at(-1).call_id, "c1");
  assert.equal(
    JSON.parse(inputs[1].input.at(-1).output).text,
    "from workspace",
  );
});

test("Hermes cannot replay a server tool, stale request or embedded example as a new SAT action", async () => {
  let invoked = 0;
  for (const text of [
    '{"satCall":"expired","name":"sat_create_task","args":{}}',
    'Example {"satCall":"expired","name":"sat_create_task","args":{}}',
    "done",
  ]) {
    const router = createRuntimeRouter(configuration, async () =>
      Response.json({
        status: "completed",
        output: [
          {
            type: "function_call",
            name: "sat_create_task",
            call_id: "untrusted",
            arguments: "{}",
          },
          {
            type: "message",
            role: "assistant",
            content: [{ type: "output_text", text }],
          },
        ],
      }),
    );
    const result = router.run("hermes", {
      agent: "main",
      session: "test",
      prompt: "check",
      toolkit: {
        definitions: [{ type: "function", name: "sat_create_task" }],
        async invoke() {
          invoked++;
        },
      },
    });
    if (text === "done") assert.equal(await result, "done");
    else await assert.rejects(result, /TOOL_ENVELOPE/);
  }
  assert.equal(invoked, 0);
});

test("unsupported run claims get one correction with no replay and require a real receipt", async () => {
  for (const recover of [true, false]) {
    let rounds = 0,
      writes = 0;
    const router = createRuntimeRouter(configuration, async () => {
      ++rounds;
      return Response.json({
        output:
          recover && rounds === 2
            ? [
                {
                  type: "function_call",
                  name: "sat_start_run",
                  arguments: '{"feature":"build","brief":"Harbor"}',
                  call_id: "launch",
                },
              ]
            : [
                {
                  type: "message",
                  role: "assistant",
                  content: [
                    {
                      type: "output_text",
                      text: "Started the Build. Run ID fake.",
                    },
                  ],
                },
              ],
      });
    });
    const result = router.run("lightweight", {
      agent: "main",
      session: "workspace:test",
      prompt: "Build a Harbor page",
      toolkit: {
        definitions: [{ name: "sat_start_run" }],
        invoke: async () => {
          writes++;
          return { id: "real-id", status: "running" };
        },
      },
    });
    if (recover) assert.match(await result, /real-id/);
    else await assert.rejects(result, /RUN_ADMISSION_UNCONFIRMED/);
    assert.equal(writes, recover ? 1 : 0);
    assert.equal(rounds, recover ? 3 : 2);
  }
});

test("a Lightweight request for saved Factory results requires a fresh read before answering", async () => {
  let rounds = 0;
  const router = createRuntimeRouter(configuration, async (_url, init) => {
    const body = JSON.parse(String(init?.body));
    if (!rounds++) {
      assert.deepEqual(body.tool_choice, {
        type: "function",
        name: "sat_factory_receipts",
      });
      return Response.json({
        output: [
          {
            type: "function_call",
            name: "sat_factory_receipts",
            arguments: "{}",
            call_id: "read",
          },
        ],
      });
    }
    assert.equal(body.tool_choice, undefined);
    assert.match(JSON.stringify(body.input), /verified/);
    return Response.json({
      output: [
        {
          type: "message",
          role: "assistant",
          content: [{ type: "output_text", text: "verified" }],
        },
      ],
    });
  });
  await router.run("lightweight", {
    agent: "main",
    session: "session",
    prompt: "Show the Factory results for 00000000-0000-4000-8000-000000000001",
    toolkit: {
      definitions: [{ name: "sat_factory_receipts" }],
      invoke: async () => ({ output: "verified" }),
    },
  });
  assert.equal(rounds, 2);
});

test("Hermes replay of a successful task stops at the saved receipt, even with reordered arguments", async () => {
  let rounds = 0, writes = 0;
  const router = createRuntimeRouter(configuration, async (_, init) => {
    const b = JSON.parse(String(init?.body));
    const satCall = b.instructions.match(/"satCall":"([^"]+)"/)?.[1];
    const args = ++rounds === 1 ? { name:"Review", body:"brief", status:"open" }
      : { status:"open", name:"Review", body:"brief" };
    return Response.json({output:[{type:"message",role:"assistant",content:[
      {type:"output_text",text:JSON.stringify({satCall,name:"sat_create_task",args})}
    ]}]});
  });
  const text = await router.run("hermes", {
    agent:"main",session:"replay",prompt:"Create a review task",
    toolkit:{definitions:[{name:"sat_create_task"}],invoke:async () => {
      writes++;
      return {id:"task_receipt",status:"open"};
    }},
  });
  assert.equal(writes,1);
  assert.match(text,/task_receipt/);
  assert.ok(rounds <= 3);
});

test("a stale completion in chat is never accepted as a fresh task receipt", async () => {
  let requests = 0;
  const router = createRuntimeRouter(configuration, async () => {
    requests++;
    return Response.json({ output: [{type:"message",role:"assistant",
      content:[{type:"output_text",text:"Created the task and scheduled it."}]}] });
  });
  const result = await router.run("lightweight", {
    agent:"main",session:"new",prompt:"Create the task",
    history:[{role:"assistant",content:"Created last week's task."}],
    toolkit:{definitions:[{name:"sat_create_task"}], scopedWrites:["sat_create_task"],
      invoke:async () => assert.fail("No invocation was requested")},
  });
  assert.equal(requests,2);
  assert.equal(result,"No workspace changes were made in this turn.");
});

test("a single confirmed Hermes task ends at the saved ID without an extra model round", async () => {
  let requests = 0;
  const router = createRuntimeRouter(configuration, async (_,init) => {
    const b=JSON.parse(String(init?.body));
    const satCall=b.instructions.match(/"satCall":"([^"]+)"/)?.[1];
    requests++;
    return Response.json({output:[{type:"message",role:"assistant",content:[{type:"output_text",
      text:JSON.stringify({satCall,name:"sat_create_task",args:{name:"Review",body:"verified",status:"open"}})}]}]});
  });
  const text=await router.run("hermes",{agent:"main",session:"single",prompt:"Create one task",
    toolkit:{definitions:[{name:"sat_create_task"}],finishSingleTask:true,invoke:async()=>({id:"task_saved",status:"open"})}});
  assert.equal(requests,1);
  assert.equal(text,"Saved task (ID task_saved).");
});
