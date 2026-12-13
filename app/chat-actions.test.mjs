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
  const same = await call("sat_update_task", { ...task, id: created.id, revision: 1 });
  assert.equal(same.revision, 1);
  assert.equal(actions.list(run.id).filter(a => a.kind === "task").length, 1);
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
  const { toolkit } = await createSatTools(ws, run, root, () => {}, signal, {},{project:true,packages:root});
  const build = await createSatTools(ws, {...run,feature:"build"}, root, undefined, signal, undefined,{project:true,packages:root});
  assert.deepEqual(
    config.tools.allow.sort(),
    [...new Set(["read", ...[...toolkit.definitions,...build.toolkit.definitions].map((item) => item.name)])].sort(),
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
  const stock = structuredClone(config);
  stock.tools.allow=stock.tools.allow.filter(name=>!["sat_read_lines", "sat_search_project", "sat_apply_patch", "sat_verify_project", "sat_prepare_preview"].includes(name));
  await writeFile(target, JSON.stringify(stock));
  assert.equal(initialize(target, source), "upgraded");
  assert.deepEqual(JSON.parse(await readFile(target, "utf8")), config);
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

test("a file-derived task needs fresh tool evidence for its named source", async (t) => {
  const { root, ws, work, run, signal } = await fixture(t, "hermes");
  const {writeFile} = await import("node:fs/promises");
  await writeFile(join(root, "brief.txt"), "Release 7F2D\n");
  await writeFile(join(root, "other.txt"), "Release ABCD\n");
  const {toolkit} = await createSatTools(ws, {
    ...run, prompt: "Search brief.txt for Release and create a task with the exact code and no other text."
  }, root, () => {}, signal);
  assert.equal(toolkit.firstRead, "search_workspace_file");
  const create = body => toolkit.invoke("sat_create_task", {name:"QA", body, status:"open"});
  await toolkit.invoke("read_workspace_file", {path:"other.txt",offset:0});
  await assert.rejects(create("ABCD"), /READ_REQUESTED_FILE_FIRST/);
  await toolkit.invoke("search_workspace_file", {path:"brief.txt",query:"Release",offset:0});
  await assert.rejects(create("ABCD"), /TASK_BODY_NOT_IN_FILE/);
  assert.equal(work.list().length,0);
  const task = await create("7F2D\n");
  assert.equal(task.body,"7F2D");
  assert.equal((await create("7F2D")).id,task.id);
  assert.equal(work.list().length,1);
});

test("schedule and publication requests cannot send unrelated actions from chat history", async (t) => {
  const {root,ws,run,signal}=await fixture(t,"hermes");
  for (const [prompt, expected] of [
    ["Mark the task done. Then schedule a pulse.",["sat_update_task","sat_create_schedule"]],
    ["Create a private artifact, then request approval to publish it.",["sat_draft_artifact","sat_publish_artifact"]],
  ]) {
    const {toolkit}=await createSatTools(ws,{...run,prompt},root,()=>{},signal,{});
    const names=toolkit.definitions.map(d=>d.name);
    assert.ok(expected.every(n=>names.includes(n)));
    for(const other of ["sat_create_task","sat_request_computer","sat_run_operation","sat_start_run"]) {
      assert.ok(!names.includes(other));
      await assert.rejects(toolkit.invoke(other,{}), /UNKNOWN_TOOL/);
    }
    assert.equal(toolkit.stopAtReview,true);
  }
});

test("exact field copies retain leading zeros and fail closed on conflicting matches", async (t) => {
  const {root,ws,run,signal,work} = await fixture(t,"hermes");
  const {writeFile} = await import("node:fs/promises");
  const file = join(root,"order.txt");
  await writeFile(file,"Order: 00045-AZ\n");
  const {toolkit} = await createSatTools(ws,{...run,
    prompt:"Read order.txt and create a task with the exact identifier after Order, no other text."
  },root,()=>{},signal);
  await toolkit.invoke("read_workspace_file",{path:"order.txt",offset:0});
  const save = body => toolkit.invoke("sat_create_task",{name:"Pack",body,status:"open"});
  await assert.rejects(save("gone"),/TASK_BODY_NOT_IN_FILE/);
  assert.equal((await save("45-AZ")).body,"00045-AZ");
  await writeFile(file,"Order: 00045-AZ\nOrder: 00046-AZ\n");
  await assert.rejects(save("00045-AZ"),/EXACT_FIELD_UNCONFIRMED/);
  assert.equal(work.list().length,1);
});

test("explicit owner requests use the right tool once and respect read-only mode", async t => {
  const {root,ws,run,signal,work}=await fixture(t,"openclaw");
  const router={run:async()=> "ordinary conversation"};
  const starts=[];
  const call = (prompt,enable=true) => execute(ws,{...run,prompt},router,{SAT_AGENT_WORKSPACE:root},signal,
    enable ? (feature,brief,op)=>{ starts.push([feature,op?.id]); return {id:"accepted",status:"running"}; } : undefined);
  await call("Build a new website for the bakery");
  await call("Generate an illustration of the harbor");
  const op=work.save(randomUUID(),0,{kind:"factory",name:"Bakery",steps:[{agent:"main",name:"Bake",instructions:"Review"}]});
  await call("Run the saved Factory named Bakery to review this offer");
  await call("Run the saved Factory named Unknown to review this offer");
  await call("Build a website if the owner approves");
  await call("Generate a photo of a lily",false);
  await call("Build a website and publish it");
  await call("Can you build a website?");
  assert.deepEqual(starts,[["build",undefined],["imagine",undefined],["factory",op.id]]);
  const id=randomUUID();
  ws.db.prepare("INSERT INTO factory_state VALUES(?,?)").run(id,JSON.stringify({ticket:{status:"review"},receipts:[{name:"Bake",output:"fresh"}]}));
  assert.match((await call("What are the saved Factory results for run "+id+"?",false)).text,/Bake.*fresh/);
});

test("review of a new draft cannot target a previous chat's artifact", async t => {
  const {ws,root,run,signal,work,actions}=await fixture(t,"lightweight");
  const old=work.save(randomUUID(),0,{name:"Old",body:"Previous",kind:"artifact",published:false});
  const {toolkit}=await createSatTools(ws,{...run,prompt:"Save a new artifact and request approval to publish it."},root,()=>{},signal);
  await assert.rejects(toolkit.invoke("sat_publish_artifact",{id:old.id,revision:1}),/CREATE_REQUESTED_DRAFT_FIRST/);
  const draft=await toolkit.invoke("sat_draft_artifact",{name:"New",body:"Current"});
  await assert.rejects(toolkit.invoke("sat_publish_artifact",{id:old.id,revision:1}),/CREATE_REQUESTED_DRAFT_FIRST/);
  await toolkit.invoke("sat_publish_artifact",{id:draft.id,revision:1});
  const proposals=actions.list(run.id).filter(a=>a.kind==="publish");
  assert.deepEqual(proposals.map(x=>x.payload.operation),[draft.id]);
  assert.equal(work.get(draft.id).published,false);
});
