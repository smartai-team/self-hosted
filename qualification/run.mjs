import { generateOpenAiImage } from "/opt/sat/dist/imagine/openaiImage.js";
import { factoryResultInstructions } from "/opt/sat/dist/factories/resultInstructions.js";
import { readFile, writeFile, mkdir, mkdtemp, rename } from "node:fs/promises";
import { randomUUID, randomBytes, createHash } from "node:crypto";
import { spawn } from "node:child_process";
import { resolve, relative } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { agentOwnedOpenClawSessionKey } from "/opt/sat/dist/openclaw/openClawSessionOwnership.js";
import { extractOpenResponsesTextFromUnknown } from "/opt/sat/dist/openclaw/openclawResponsesText.js";
import { sortChatMessagesForDisplay } from "/opt/sat/dist/chat/chatMessageOrder.js";
import { runBuildCopilotWorkspaceWrite } from "/opt/sat/dist/build/workspaceWrite.js";
import { executeFactoryTick } from "/opt/sat/dist/factories/execute.js";
import {
  FactoryDefinitionSchema,
  matchesFactorySchedule,
} from "/opt/sat/dist/factories/factoryWorkflow.js";

const root = await mkdtemp("/tmp/sat-qualification-");
const token = randomBytes(32).toString("hex");
const chunks = [];
for await (const chunk of process.stdin) chunks.push(chunk);
const key = Buffer.concat(chunks).toString("utf8").trim();
if (!key) throw new Error("Pass a test provider key on stdin.");
const state = root + "/state";
const workspace = root + "/workspace";
await mkdir(state, { mode: 0o700 });
await mkdir(workspace);
const config = {
  gateway: {
    mode: "local",
    bind: "loopback",
    port: 18789,
    auth: { mode: "token", token },
    http: { endpoints: { responses: { enabled: true } } },
  },
  agents: {
    defaults: {
      model: { primary: "openai/gpt-4.1-mini" },
      workspace,
      skipBootstrap: true,
    },
    entries: { main: {} },
  },
  tools: { allow: ["read"], fs: { workspaceOnly: true } },
};
await writeFile(state + "/openclaw.json", JSON.stringify(config), {
  mode: 0o600,
});
const gateway = spawn(
  process.execPath,
  ["/app/openclaw.mjs", "gateway", "--port", "18789"],
  {
    cwd: "/app",
    env: {
      ...process.env,
      HOME: root,
      OPENCLAW_STATE_DIR: state,
      OPENCLAW_CONFIG_PATH: state + "/openclaw.json",
      OPENCLAW_GATEWAY_TOKEN: token,
      OPENAI_API_KEY: key,
    },
    stdio: ["ignore", "pipe", "pipe"],
  },
);
let gatewayLog = "";
for (const stream of [gateway.stdout, gateway.stderr])
  stream.on("data", (chunk) => {
    gatewayLog = (gatewayLog + chunk).slice(-20000);
  });
let stage = "readiness";
let calls = 0;
function report(data) {
  console.log(JSON.stringify(data));
}
async function persist(name, obj) {
  const path = root + "/" + name;
  await writeFile(path + ".new", JSON.stringify(obj));
  await rename(path + ".new", path);
}
async function load(name) {
  return JSON.parse(await readFile(root + "/" + name, "utf8"));
}
async function turn(sessionKey, prompt, signal = AbortSignal.timeout(120000)) {
  calls++;
  const res = await fetch("http://127.0.0.1:18789/v1/responses", {
    method: "POST",
    headers: {
      Authorization: "Bearer " + token,
      "Content-Type": "application/json",
      "x-openclaw-agent-id": "main",
      "x-openclaw-session-key": agentOwnedOpenClawSessionKey(
        "main",
        sessionKey,
      ),
    },
    body: JSON.stringify({
      model: "openclaw/main",
      input: prompt,
      stream: false,
      ...(stage === "factory"
        ? { instructions: factoryResultInstructions }
        : {}),
    }),
    signal,
  });
  const json = await res.json();
  if (!res.ok || json.status === "failed")
    throw Error(
      "GATEWAY_" +
        res.status +
        "_" +
        String(json.error?.code ?? "UNCLASSIFIED")
          .replace(/[^A-Za-z0-9_.-]/g, "")
          .slice(0, 65),
    );
  if (
    !Array.isArray(json.output) ||
    !json.output.some((x) =>
      x.content?.some((p) => p.type === "output_text" && p.text?.trim()),
    )
  )
    throw Error("MISSING_ASSISTANT_OUTPUT");

  return extractOpenResponsesTextFromUnknown(json).trim();
}
try {
  let ready = false;
  for (let i = 0; i < 75; i++) {
    if (gateway.exitCode !== null)
      throw Error("GATEWAY_EXIT_" + gateway.exitCode);
    try {
      if ((await fetch("http://127.0.0.1:18789/readyz")).ok) {
        ready = true;
        break;
      }
    } catch {}
    await delay(1000);
  }
  if (!ready) throw Error("GATEWAY_READY_TIMEOUT");
  report({ stage, result: "ready" });
  if (process.argv[2] !== "--factory-only") {
    stage = "chat";
    const marker = "SAT-" + randomUUID().slice(0, 8);
    const prompt = "Reply with exactly " + marker;
    const user = {
      id: randomUUID(),
      createdAt: new Date().toISOString(),
      role: "user",
      text: prompt,
    };
    const reply = await turn("qualification-chat", prompt);
    if (!reply.includes(marker)) throw Error("CHAT_MARKER_MISSING");
    await persist(
      "chat.json",
      sortChatMessagesForDisplay([
        user,
        {
          id: randomUUID(),
          createdAt: new Date().toISOString(),
          role: "assistant",
          text: reply,
        },
      ]),
    );
    if ((await load("chat.json"))[1].text !== reply)
      throw Error("CHAT_PERSISTENCE");
    report({ stage, result: "persisted", messages: 2 });
    stage = "build";
    const html = (
      await turn(
        "qualification-build",
        "Return only a complete, static HTML document for a welcome page. Use an h1 containing exactly Orbit Desk. No scripts or markdown fences.",
      )
    )
      .replace(/^\s*```(?:html)?\s*/i, "")
      .replace(/\s*```\s*$/, "");
    if (!/<h1\b[^>]*>\s*Orbit Desk\s*<\/h1>/i.test(html))
      throw Error("BUILD_HTML_INVALID");
    const built = await runBuildCopilotWorkspaceWrite({
      workspaceAgentId: "main",
      files: [{ path: "build/qualification/index.html", content: html }],
      safeRelPath: (path) => {
        if (path !== "build/qualification/index.html")
          throw Error("BAD_TEST_PATH");
        return path;
      },
      writeSnapshot: async (files) => {
        for (const [name, contents] of Object.entries(files)) {
          const full = resolve(root, name);
          if (relative(root, full).startsWith(".."))
            throw Error("OUTSIDE_ROOT");
          await mkdir(resolve(full, ".."), { recursive: true });
          await writeFile(full, contents);
        }
      },
    });
    if (
      !built.ok ||
      (await readFile(
        root + "/workspace/build/qualification/index.html",
        "utf8",
      )) !== html
    )
      throw Error("BUILD_WRITE_FAILED");
    report({
      stage,
      result: "saved-generated-html",
      bytes: Buffer.byteLength(html),
      sha256: createHash("sha256").update(html).digest("hex"),
    });
    stage = "imagine";
    let providerStatus;
    const image = await generateOpenAiImage(
      {
        cred: { value: key },
        prompt:
          "A simple teal circle centered on a plain white square background.",
        aspectRatio: "1:1",
      },
      {
        fetch: async (url, init) => {
          const response = await fetch(url, {
            ...init,
            signal: AbortSignal.timeout(180000),
          });
          providerStatus = response.status;
          return response;
        },
        json: (response) => response.json(),
        download: async () => {
          throw new Error("The test requires an inline provider image");
        },
      },
    );
    const magic = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);
    if (!image.bytes.subarray(0, 8).equals(magic))
      throw new Error("PNG signature missing");
    const width = image.bytes.readUInt32BE(16);
    const height = image.bytes.readUInt32BE(20);
    if (width < 256 || height !== width)
      throw new Error("Unexpected dimensions");
    await writeFile(root + "/imagine.png", image.bytes);
    report({
      stage,
      providerStatus,
      width,
      height,
      bytes: image.bytes.length,
      sha256: createHash("sha256").update(image.bytes).digest("hex"),
    });
  }
  stage = "factory";
  const f = FactoryDefinitionSchema.parse({
    id: randomUUID(),
    revision: 1,
    tickToken: randomUUID(),
    cadence: "paused",
    scheduleState: "paused",
    pendingManualId: randomUUID(),
    lastTickAt: null,
    name: "Launch brief",
    objective: "Draft a one-sentence welcome announcement for Orbit Desk.",
    owner: "owner@example.test",
    agentMode: "single",
    agentId: "main",
    approvalLevel: "l1",
    steps: [
      {
        id: randomUUID(),
        agentId: "main",
        name: "Draft",
        instructions: "Write the requested announcement and a short handoff.",
      },
    ],
    updatedAt: new Date().toISOString(),
  });
  const id = randomUUID();
  await persist("factory.json", f);
  await persist("ticket.json", {
    id,
    createdAt: new Date().toISOString(),
    title: "Welcome announcement",
    description:
      "Write one sentence welcoming readers to Orbit Desk. The supplied ticket contains the full brief. If you need the on-disk brief, read BRIEF.md in the current workspace. No integrations or external research are required.",
    status: "assigned",
    factoryIds: [f.id],
    storyPoints: 1,
    requiresApproval: true,
  });
  await persist("receipts.json", []);
  await writeFile(
    workspace + "/BRIEF.md",
    "# Orbit Desk launch brief\nOrbit Desk is a shared workspace. Welcome readers to Orbit Desk in one sentence. Deliver the sentence on this ticket for owner review.\n",
  );
  const outcome = await executeFactoryTick(f, id, {
    getCurrentFactory: () => load("factory.json"),
    getTicket: async (i) => (i === id ? load("ticket.json") : null),
    changeTicket: async (i, change, fence) => {
      if (
        i !== id ||
        (fence && !matchesFactorySchedule(await load("factory.json"), fence))
      )
        return null;
      const t = await load("ticket.json");
      const patch = change(t);
      if (!patch) return null;
      await persist("ticket.json", { ...t, ...patch });
      return load("ticket.json");
    },
    listResults: () => load("receipts.json"),
    putResult: async (i, r) => {
      if (i !== id) throw Error("WRONG_TICKET");
      const rows = await load("receipts.json");
      if (rows.some((x) => x.claimId === r.claimId)) return false;
      await persist("receipts.json", [...rows, r]);
      return true;
    },
    assertAgentAllowed: async (_f, agent) => {
      if (agent !== "main") throw Error("AGENT_DENIED");
    },
    prepareAgentSession: async (agent, session) => {
      agentOwnedOpenClawSessionKey(agent, session);
    },
    runAgent: async ({ sessionKey, prompt, signal }) => {
      const text = await turn(sessionKey, prompt, signal);
      try {
        const obj = JSON.parse(
          text
            .trim()
            .replace(/^`{3}(?:json)?\s*/i, "")
            .replace(/\s*`{3}$/, ""),
        );
        report({
          stage: "factory-response",
          outcome: ["complete", "revise", "blocked"].includes(obj.outcome)
            ? obj.outcome
            : "invalid",
          outputType: typeof obj.output,
          handoffType: typeof obj.handoff,
          approvalType: typeof obj.approved,
        });
      } catch {
        report({
          stage: "factory-response",
          format: "unparseable",
          length: text.length,
        });
      }
      return text;
    },
  });
  const ticket = await load("ticket.json");
  const evidence = await load("receipts.json");
  report({
    stage: "receipts",
    results: evidence.map((r) => ({
      step: r.name,
      outcome: r.outcome,
      outputLength: r.output?.length,
      handoffLength: r.handoff?.length ?? 0,
    })),
  });
  if (
    outcome !== "review" ||
    ticket.factoryRun?.state !== "complete" ||
    evidence.length < 3 ||
    !evidence.every((e) => e.output?.length)
  )
    throw Error(
      "FACTORY_" + outcome + "_" + (ticket.factoryRun?.error ?? "UNKNOWN"),
    );
  report({
    stage,
    result: "completed-for-owner-review",
    receipts: evidence.length,
    providerTurns: calls,
  });
} catch (err) {
  const reason = String(err.message);
  const summary = Array.isArray(err.issues)
    ? "SCHEMA_" + err.issues.map((i) => i.path.join(".")).join("_")
    : /^[A-Z0-9_a-z.-]{1,120}$/.test(reason)
      ? reason
      : "RUNTIME_ERROR";
  report({
    stage,
    result: "failed",
    code: summary,
    providerTurns: calls,
    diagnostics: [
      ...new Set(
        gatewayLog.match(
          /invalid config|permission denied|EACCES|out of memory|misconfigured|gateway started|Missing API key|scope[^\s,:]+|MissingSecretEnvError|insufficient_quota/gi,
        ) || [],
      ),
    ],
  });
  process.exitCode = 1;
} finally {
  gateway.kill("SIGTERM");
  setTimeout(() => gateway.kill("SIGKILL"), 6000).unref();
}
