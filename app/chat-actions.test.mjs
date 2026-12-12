import test from "node:test";
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { chatActions } from "./chat-actions.mjs";
import { createSatTools } from "./sat-tools.mjs";
import { workspaceOperations } from "./operations.mjs";
import { openWorkspace } from "./store.mjs";
import { execute } from "./actions.mjs";
import { createRuntimeRouter } from "../dist/runtime/engines.js";

async function fixture(t, runtime) {
  const root = await mkdtemp(join(tmpdir(), "sat-chat-"));
  const ws = openWorkspace(join(root, "data"));
  t.after(async () => {
    ws.close();
    await rm(root, { recursive: true, force: true });
  });
  ws.select(runtime, 0);
  const work = workspaceOperations(ws.db);
  const actions = chatActions(ws.db);
  const run = ws.admit(randomUUID(), "chat", "Use the SAT tools").run;
  const signal = new AbortController().signal;
  const finish = () =>
    ws.db.prepare("UPDATE runs SET status='complete' WHERE id=?").run(run.id);
  return { root, ws, work, actions, run, signal, finish };
}
for (const runtime of ["openclaw", "hermes", "lightweight"]) {
  test(
    runtime +
      " chat sees the same Factory receipts, search, Imagine and mutation tools",
    async (t) => {
      const { root, ws, run, signal } = await fixture(t, runtime);
      const factory = randomUUID();
      ws.db.prepare("INSERT INTO factory_state VALUES(?,?)").run(
        factory,
        JSON.stringify({
          ticket: { status: "review" },
          receipts: [{ name: "Check", output: "confirmed" }],
        }),
      );
      const env = {
        SAT_AGENT_WORKSPACE: root,
        OPENAI_API_KEY: "fixture",
        OPENCLAW_BASE_URL: "https://claw.invalid",
        OPENCLAW_GATEWAY_TOKEN: "fixture",
        HERMES_BASE_URL: "https://hermes.invalid",
        HERMES_API_KEY: "fixture",
      };
      let round = 0;
      const starts = [];
      const router = createRuntimeRouter(env, async (_url, init) => {
        const body = JSON.parse(init.body);
        const tools =
          runtime === "hermes"
            ? JSON.parse(body.instructions.split("\n").at(-1))
            : body.tools;
        const names = tools.map((tool) => tool.name);
        for (const name of [
          "sat_create_task",
          "sat_update_task",
          "sat_factory_receipts",
          "search_workspace_file",
          "sat_create_schedule",
          "sat_update_schedule",
          "sat_publish_artifact",
          "sat_start_run",
          "sat_run_operation",
        ])
          assert.ok(names.includes(name), name);
        const message = (text) => ({
          type: "message",
          role: "assistant",
          content: [{ type: "output_text", text }],
        });
        if (round === 1)
          assert.match(
            JSON.stringify(body.input.at(runtime === "openclaw" ? -2 : -1)),
            /confirmed/,
          );
        if (round === 2) {
          assert.match(
            JSON.stringify(body.input.at(runtime === "openclaw" ? -2 : -1)),
            /child-id/,
          );
          return Response.json({ output: [message("started")] });
        }
        const [name, args] =
          round++ === 0
            ? ["sat_factory_receipts", { id: factory }]
            : ["sat_start_run", { feature: "imagine", brief: "test" }];
        const satCall = body.instructions.match(/"satCall":"([^"]+)"/)?.[1];
        return Response.json({
          output: [
            runtime === "hermes"
              ? message(JSON.stringify({ satCall, name, args }))
              : {
                  type: "function_call",
                  call_id: String(round),
                  name,
                  arguments: JSON.stringify(args),
                },
          ],
        });
      });
      const result = await execute(
        ws,
        run,
        router,
        env,
        signal,
        (feature, brief) => {
          starts.push([feature, brief]);
          const child = ws.admitChild(run.id, feature, brief, "child-id").run;
          return { id: child.id, status: child.status };
        },
      );
      assert.equal(result.text, "Started child-id. Follow progress and check the result in Recent runs.\n\nRecorded Factory steps (" + factory + ")\nCheck — confirmed");
      assert.deepEqual(starts, [["imagine", "test"]]);
      const image = ws.get("child-id");
      assert.equal(image.runtime, runtime);
      const png =
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRukAAAAASUVORK5CYII=";
      t.mock.method(globalThis, "fetch", async (url, request) => {
        assert.equal(
          String(url),
          "https://api.openai.com/v1/images/generations",
        );
        assert.equal(JSON.parse(request.body).prompt, "test");
        return Response.json({ data: [{ b64_json: png }] });
      });
      assert.equal(
        (await execute(ws, image, router, env, signal)).image.toString(
          "base64",
        ),
        png,
      );
      assert.deepEqual(
        ws.db
          .prepare("SELECT tool FROM tool_history WHERE run=? ORDER BY id")
          .all(run.id)
          .map((x) => x.tool),
        ["sat_factory_receipts", "sat_start_run"],
      );
      const readOnly = await createSatTools(
        ws,
        run,
        root,
        undefined,
        signal,
        {},
      );
      assert.ok(
        !readOnly.toolkit.definitions.some((d) =>
          /create|update|publish|draft|start|request|run_operation/.test(
            d.name,
          ),
        ),
      );
    },
  );
}

test("private edits reject stale writes and replay, approvals pin the reviewed draft and timer", async (t) => {
  const { root, ws, work, actions, run, signal, finish } = await fixture(
    t,
    "hermes",
  );
  const call = (await createSatTools(ws, run, root, () => {}, signal)).toolkit
    .invoke;
  const task = { name: "Review", body: "body", status: "open" };
  const created = await call("sat_create_task", task);
  assert.equal((await call("sat_create_task", task)).id, created.id);
  const update = { ...task, id: created.id, revision: 1, status: "done" };
  assert.equal((await call("sat_update_task", update)).revision, 2);
  await assert.rejects(call("sat_update_task", update), /WORK_CHANGED/);
  const draft = await call("sat_draft_artifact", {
    name: "Proof",
    body: "draft",
  });
  const proposal = await call("sat_publish_artifact", {
    id: draft.id,
    revision: 1,
  });
  assert.equal(work.get(draft.id).published, false);
  assert.throws(() => actions.resolve(proposal.id, true), /REVIEW_UNAVAILABLE/);
  await call("sat_update_artifact", {
    id: draft.id,
    revision: 1,
    name: "Proof",
    body: "private change",
  });
  const pulse = work.save(randomUUID(), 0, {
    kind: "pulse",
    name: "Team",
    instructions: "Review",
  });
  const timer = randomUUID();
  work.schedule(timer, pulse.id, "Before", 60);
  const change = await call("sat_update_schedule", {
    id: timer,
    minutes: 90,
    brief: "After",
  });
  const stale = await call("sat_update_schedule", {
    id: timer,
    minutes: 120,
    brief: "Conflict",
  });
  const declined = await call("sat_create_schedule", {
    operation: pulse.id,
    minutes: 15,
    brief: "No",
  });
  assert.equal(actions.timer(timer).minutes, 60);
  finish();
  assert.throws(() => actions.resolve(proposal.id, true), /WORK_CHANGED/);
  assert.equal(work.get(draft.id).published, false);
  actions.resolve(declined.id, false);
  assert.equal(actions.timer(declined.id), undefined);
  actions.resolve(change.id, true);
  assert.equal(actions.timer(timer).minutes, 90);
  assert.equal(actions.timer(timer).brief, "After");
  assert.throws(() => actions.resolve(stale.id, true), /SCHEDULE_CHANGED/);
  assert.throws(() => actions.resolve(change.id, true), /REVIEW_UNAVAILABLE/);
  await assert.rejects(call("sat_create_task", task), /RUN_INTERRUPTED/);
});

test("the OpenClaw allowlist matches only native read and registered owner tools", async (t) => {
  const { ws, run, root, signal } = await fixture(t, "openclaw");
  const { readFile } = await import("node:fs/promises");
  const config = JSON.parse(
    await readFile(new URL("../deploy/openclaw.json", import.meta.url), "utf8"),
  );
  const { toolkit } = await createSatTools(ws, run, root, () => {}, signal, {});
  assert.deepEqual(
    config.tools.allow.sort(),
    ["read", ...toolkit.definitions.map((item) => item.name)].sort(),
  );
  assert.equal(config.tools.fs.workspaceOnly, true);
});

test("gateway upgrade only applies to the original stock read-only template", async (t) => {
  const { initialize } = await import("../deploy/init-openclaw.mjs");
  const { readFile, writeFile } = await import("node:fs/promises");
  const { root } = await fixture(t, "openclaw");
  const source = new URL("../deploy/openclaw.json", import.meta.url);
  const config = JSON.parse(await readFile(source, "utf8"));
  const target = join(root, "gateway.json");
  assert.equal(initialize(target, source), "new");
  assert.equal(initialize(target, source), "current");
  config.tools.allow = ["read"];
  await writeFile(target, JSON.stringify(config));
  assert.equal(initialize(target, source), "upgraded");
  config.tools.deny = ["sat_create_task"];
  await writeFile(target, JSON.stringify(config));
  assert.equal(initialize(target, source), "custom");
  assert.deepEqual(JSON.parse(await readFile(target, "utf8")), config);
});

test("a requested Build cannot be replaced by unrelated writes", async (t) => {
  const {root, ws, run, signal}=await fixture(t,"openclaw");
  const starts=[];
  const {toolkit}=await createSatTools(ws,{...run,prompt:"Please start a Build for the harbor"},root,
    (feature,brief)=>starts.push([feature,brief]),signal);
  assert.ok(!toolkit.definitions.some(t=>t.name==="sat_publish_artifact"));
  await assert.rejects(toolkit.invoke("sat_draft_artifact",{}), /UNKNOWN_TOOL/);
  await assert.rejects(toolkit.invoke("sat_start_run",{feature:"imagine",brief:"x"}),/EXPECTED_BUILD/);
  await toolkit.invoke("sat_start_run",{feature:"Build",brief:"harbor"});
  assert.deepEqual(starts,[["build","harbor"]]);
});
