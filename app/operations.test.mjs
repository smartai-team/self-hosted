import assert from "node:assert/strict";
import test from "node:test";
import { once } from "node:events";
import { randomUUID } from "node:crypto";
import { mkdtemp, mkdir, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openWorkspace } from "./store.mjs";
import { startWorkspace } from "./server.mjs";
import { workspaceOperations } from "./operations.mjs";

test("the owner API routes saved operations to each selected engine and keeps their results", async (t) => {
  const dir = await mkdtemp(join(tmpdir(), "sat-parity-"));
  const root = join(dir, "shared"),
    skill = join(root, "skills", "brief");
  await mkdir(skill, { recursive: true });
  await writeFile(join(skill, "SKILL.md"), "Use the qualification skill.");
  await writeFile(join(root, "SOUL.md"), "test identity");
  await writeFile(
    join(dir, "connectors.json"),
    JSON.stringify({ report: { url: "https://fixture.invalid/report" } }),
  );
  const send = globalThis.fetch,
    calls = [];
  t.mock.method(globalThis, "fetch", async (url, init) => {
    const parsed = new URL(url);
    if (parsed.href === "https://fixture.invalid/report")
      return new Response("fixture connector value");
    assert.ok(
      ["claw.invalid", "hermes.invalid", "api.openai.com"].includes(
        parsed.hostname,
      ),
      "unexpected destination",
    );
    const body = JSON.parse(init.body);
    const session = new Headers(init.headers).get("x-openclaw-session-key");
    if (session)
      assert.ok(
        !session.includes(":subagent:"),
        "SAT children use their own session namespace",
      );
    calls.push({ host: parsed.hostname, body });
    const text = body.instructions?.includes("Factory step")
      ? JSON.stringify({
          outcome: "complete",
          output: "fixture receipt",
          handoff: "review the fixture",
          approved: true,
        })
      : "fixture result " + calls.length;
    return Response.json({
      status: "completed",
      output: [
        {
          type: "message",
          role: "assistant",
          content: [
            {
              type: "output_text",
              text:
                typeof body.input === "string" &&
                body.input.includes("paired fixture")
                  ? '{"kind":"press","target":0}'
                  : text,
            },
          ],
        },
      ],
    });
  });
  const token = randomUUID(),
    relay = randomUUID(),
    number = "+15550100001";
  const env = {
    SAT_OWNER_TOKEN: token,
    OPENCLAW_BASE_URL: "https://claw.invalid",
    OPENCLAW_GATEWAY_TOKEN: "x",
    HERMES_BASE_URL: "https://hermes.invalid",
    HERMES_API_KEY: "y",
    OPENAI_API_KEY: "fixture",
    SAT_DATA_DIR: dir,
    SAT_AGENT_WORKSPACE: root,
    PORT: "0",
    SAT_CONNECTORS_FILE: join(dir, "connectors.json"),
    SAT_SMS_RELAY_TOKEN: relay,
    SAT_SMS_OWNER_NUMBER: number,
  };
  const server = startWorkspace(env);
  try {
    await once(server, "listening");
    const base = "http://127.0.0.1:" + server.address().port;
    const key = "Basic " + Buffer.from("owner:" + token).toString("base64");
    const request = (path, payload, authorization = key) =>
      send(base + path, {
        method: payload ? "POST" : "GET",
        headers: { "content-type": "application/json", authorization },
        body: payload && JSON.stringify(payload),
        redirect: "error",
      });
    async function api(path, payload, status, auth) {
      const res = await request(path, payload, auth);
      const data = await res.json();
      assert.equal(res.status, status, JSON.stringify(data));
      return data;
    }
    async function finished(id) {
      for (let n = 0; n < 100; n++) {
        const run = await api("/api/runs/" + id, undefined, 200);
        if (run.status !== "running") {
          assert.equal(run.status, "complete", run.error);
          return run;
        }
        await new Promise((resolve) => setTimeout(resolve, 10));
      }
      assert.fail("Run did not finish");
    }
    await api("/api/operations", undefined, 401, "");
    await api("/api/sms/inbound", { from: number }, 401, "Bearer wrong");
    const row = (value) =>
      api(
        "/api/operations/save",
        { id: randomUUID(), revision: 0, value },
        200,
      );
    const steps = [
      {
        name: "Research",
        agent: "analyst",
        instructions: "Gather the evidence.",
      },
      {
        name: "Review",
        agent: "editor",
        instructions: "Review the deliverable.",
      },
    ];
    const definitions = [
      await row({ kind: "workflow", name: "Brief", steps }),
      await row({ kind: "factory", name: "Review", steps }),
      await row({
        kind: "delegation",
        name: "Ask analyst",
        agent: "analyst",
        instructions: "Give the main agent your analysis.",
      }),
      await row({ kind: "skill", name: "Briefing", skill: "brief" }),
      await row({
        kind: "pulse",
        name: "Morning check",
        instructions: "Review current priorities.",
      }),
      await row({ kind: "connector", name: "Report", connector: "report" }),
    ];
    let revision = 0;
    for (const [runtime, host] of [
      ["openclaw", "claw.invalid"],
      ["hermes", "hermes.invalid"],
      ["lightweight", "api.openai.com"],
    ]) {
      revision = (await api("/api/runtime", { runtime, revision }, 200))
        .revision;
      for (const def of definitions) {
        const id = randomUUID(),
          body = { id, operation: def.id, brief: "Prepare the fixture brief" };
        const start = calls.length;
        await api("/api/operations/run", body, 202);
        const run = await finished(id);
        assert.equal(run.runtime, runtime);
        assert.equal(run.operation.revision, 1);
        assert.equal(run.feature, def.kind);
        const turns = calls.slice(start);
        assert.ok(
          turns.length >= 1 && turns.every((call) => call.host === host),
        );
        if (def.kind === "skill")
          assert.match(turns[0].body.instructions, /qualification skill/);
        if (def.kind === "connector")
          assert.match(
            JSON.stringify(turns[0].body.input),
            /fixture connector value/,
          );
        if (["workflow", "delegation"].includes(def.kind)) {
          assert.equal(turns.length, 2);
          assert.match(
            JSON.stringify(turns[1].body.input),
            /Previous step result/,
          );
        }
        if (def.kind === "delegation") {
          const state = await api("/api/workspace", undefined, 200);
          const child = state.runs.find(
            (r) => r.feature === "agent" && r.runtime === runtime,
          );
          assert.ok(child && child.id !== run.id);
          assert.equal((await finished(child.id)).operation.parent, run.id);
        }
        if (def.kind === "pulse")
          assert.match(
            JSON.stringify(turns[0].body.input),
            /Workspace snapshot/,
          );
        if (def.kind === "factory")
          assert.match(run.result, /Research[\s\S]*Review/);
        await api("/api/operations/run", body, 200);
        assert.equal(calls.length, start + turns.length);
      }
      const slash = async (prompt, allowActions = true) => {
        const request = {
          id: randomUUID(),
          feature: "chat",
          prompt,
          allowActions,
        };
        await api("/api/runs", request, 202);
        return await finished(request.id);
      };
      assert.equal(
        (await slash("/file SOUL.md", false)).result,
        "test identity",
      );
      const document = await slash(
        "/artifact " + runtime + " note\nWrite a note for approval",
      );
      assert.match(document.result, /Saved draft artifact/);
      const owned = (await api("/api/operations", undefined, 200)).entries.find(
        (e) => e.name === runtime + " note",
      );
      assert.ok(owned && !owned.published);
      const delegated = await slash("/run Ask analyst\nSummarize the research");
      const childId = delegated.result.match(/\(([0-9a-f-]{36})\)/)[1];
      assert.equal((await finished(childId)).runtime, runtime);
      for (const surface of ["browser", "desktop"]) {
        const device = await api("/api/computer/pair", { surface }, 201);
        const access = "Bearer " + device.token;
        const plan = await api(
          "/api/computer/next",
          {
            surface,
            app: "Fixture",
            task: "paired fixture",
            elements: [
              {
                id: 0,
                role: "button",
                label: "Next",
                press: true,
                write: false,
              },
            ],
          },
          200,
          access,
        );
        assert.equal(calls.at(-1).host, "api.openai.com"); // Shared, separately authorized planning path.
        assert.deepEqual(plan.action, { kind: "press", target: 0 });
        await api("/api/computer/apply", { id: plan.id }, 200, access);
        await api("/api/computer/apply", { id: plan.id }, 409, access);
        await api("/api/computer/revoke", { id: device.id }, 200);
      }
      const sms = { id: runtime, from: number, text: "Draft a response" };
      const inbound = await api(
        "/api/sms/inbound",
        sms,
        202,
        "Bearer " + relay,
      );
      assert.equal((await finished(inbound.id)).runtime, runtime);
      assert.equal(
        (await api("/api/sms/inbound", sms, 200, "Bearer " + relay)).id,
        inbound.id,
      );
    }
    const artifact = await row({
      kind: "artifact",
      name: "Report",
      body: "first",
      published: false,
    });
    await api("/published/" + artifact.id, undefined, 404, "");
    const update = {
      id: artifact.id,
      revision: 1,
      value: {
        kind: "artifact",
        name: "Report",
        body: "second",
        published: true,
      },
    };
    await api("/api/operations/save", update, 200);
    await api("/api/operations/save", update, 409);
    const page = await request("/published/" + artifact.id, undefined, "");
    assert.equal(page.status, 200);
    assert.match(page.headers.get("content-type"), /text\/plain/);
    assert.equal(await page.text(), "second");
    await api("/api/operations/delete", { id: artifact.id, revision: 2 }, 200);
    await api("/published/" + artifact.id, undefined, 404, "");
    const task = await row({
      kind: "task",
      name: "Proofread",
      body: "Read the draft",
      status: "open",
    });
    await api(
      "/api/operations/save",
      {
        id: task.id,
        revision: 1,
        value: {
          kind: "task",
          name: task.name,
          body: task.body,
          status: "done",
        },
      },
      200,
    );
    const list = await api("/api/operations", undefined, 200);
    assert.equal(
      list.entries.find((entry) => entry.id === task.id).status,
      "done",
    );
  } finally {
    await new Promise((resolve) => server.close(resolve));
    await rm(dir, { recursive: true, force: true });
  }
});

test("schedule admission is durable, remembers the selected engine and coalesces missed pulses", async () => {
  const dir = await mkdtemp(join(tmpdir(), "sat-pulse-"));
  let db = openWorkspace(dir);
  try {
    const id = randomUUID(),
      timer = randomUUID();
    let ops = workspaceOperations(db.db);
    const pulse = ops.save(id, 0, {
      kind: "pulse",
      name: "Daily check",
      instructions: "Review today's tasks.",
    });
    ops.schedule(timer, id, "Status", 60, 0);
    assert.throws(() => ops.tick(db.admit, 3600000), /SELECT_RUNTIME_FIRST/);
    db.select("hermes", 0);
    const run = ops.tick(db.admit, 7200000);
    assert.equal(run.runtime, "hermes");
    assert.equal(run.operation.id, pulse.id);
    assert.equal(ops.tick(db.admit, 7200000), undefined);
    db.close();
    db = openWorkspace(dir);
    ops = workspaceOperations(db.db);
    db.select("openclaw", 1);
    assert.equal(db.get(run.id).runtime, "hermes");
    assert.equal(ops.tick(db.admit, 10800000).runtime, "openclaw");
    ops.remove(id, 1);
    assert.equal(ops.tick(db.admit, 14400000), undefined);
  } finally {
    db.close();
    await rm(dir, { recursive: true, force: true });
  }
});

test("task completion is server dated and reopening preserves the deadline", async (t) => {
  const { DatabaseSync } = await import("node:sqlite");
  const db = new DatabaseSync(":memory:");
  t.after(() => db.close());
  const work = workspaceOperations(db);
  const id = randomUUID();
  const task = {kind: "task", name: "Report", body: "", status: "done"};
  const dueAt = "2026-12-01T00:00:00.000Z";
  assert.throws(() => work.save(id, 0, {...task, dueAt: "invalid"}));
  assert.throws(() => work.save(id, 0, {...task, completedAt: dueAt}));
  const completed = work.save(id, 0, {...task, dueAt});
  assert.ok(Number.isFinite(Date.parse(completed.completedAt)));
  assert.equal(work.save(id, 1, task).completedAt, completed.completedAt);
  const reopened = work.save(id, 2, {...task, status: "doing"});
  assert.equal(reopened.completedAt, undefined);
  assert.equal(reopened.dueAt, dueAt);
  assert.equal(work.save(id, 3, {...task, dueAt: null}).dueAt, null);
});
