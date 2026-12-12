import { createSatTools } from "./sat-tools.mjs";
import { randomUUID } from "node:crypto";
import { factoryResultInstructions } from "../dist/factories/resultInstructions.js";
import {
  FactoryDefinitionSchema,
  matchesFactorySchedule,
} from "../dist/factories/factoryWorkflow.js";
import { executeFactoryTick } from "../dist/factories/execute.js";
import { generateOpenAiImage } from "../dist/imagine/openaiImage.js";
import { runBuildCopilotWorkspaceWrite } from "../dist/build/workspaceWrite.js";

async function runFactory(workspace, run, turn) {
  const id = randomUUID();
  const factory = FactoryDefinitionSchema.parse({
    id: randomUUID(),
    revision: 1,
    tickToken: randomUUID(),
    cadence: "paused",
    scheduleState: "paused",
    pendingManualId: run.id,
    lastTickAt: null,
    name: "Draft and review",
    objective: run.prompt.slice(0, 850),
    owner: "owner@workspace.local",
    agentMode: "single",
    agentId: "main",
    approvalLevel: "l1",
    steps: [
      {
        id: randomUUID(),
        agentId: "main",
        name: "Draft",
        instructions:
          "Complete the supplied brief and hand the deliverable to the reviewer.",
      },
    ],
    updatedAt: new Date().toISOString(),
  });
  const ticket = {
    id,
    createdAt: new Date().toISOString(),
    title: "Workspace brief",
    description: run.prompt,
    status: "assigned",
    factoryIds: [factory.id],
    storyPoints: 1,
    requiresApproval: true,
  };
  const save = (state) =>
    workspace.db
      .prepare(
        "UPDATE factory_state SET state=? WHERE id=? AND EXISTS (SELECT 1 FROM runs WHERE id=factory_state.id AND status='running')",
      )
      .run(JSON.stringify(state), run.id);
  const load = () =>
    JSON.parse(
      workspace.db
        .prepare("SELECT state FROM factory_state WHERE id=?")
        .get(run.id).state,
    );
  workspace.db
    .prepare("INSERT INTO factory_state VALUES (?,?)")
    .run(run.id, JSON.stringify({ factory, ticket, receipts: [] }));
  const conversations = new Map();
  const outcome = await executeFactoryTick(factory, id, {
    getCurrentFactory: async () => load().factory,
    getTicket: async (key) => (key === id ? load().ticket : null),
    changeTicket: async (key, change, fence) => {
      const state = load();
      if (
        key !== id ||
        (fence && !matchesFactorySchedule(state.factory, fence))
      )
        return null;
      const patch = change(state.ticket);
      if (!patch) return null;
      state.ticket = { ...state.ticket, ...patch };
      save(state);
      return state.ticket;
    },
    listResults: async () => load().receipts,
    putResult: async (key, receipt) => {
      const state = load();
      if (
        key !== id ||
        state.receipts.some((r) => r.claimId === receipt.claimId)
      )
        return false;
      state.receipts.push(receipt);
      save(state);
      return true;
    },
    assertAgentAllowed: async (_factory, agent) => {
      if (agent !== "main") throw Error("AGENT_UNAVAILABLE");
    },
    prepareAgentSession: async (agent, session) => {
      if (agent !== "main" || !session) throw Error("SESSION_UNAVAILABLE");
    },
    runAgent: async ({ agentId, sessionKey, prompt, signal }) => {
      const history = conversations.get(sessionKey) || [];
      const answer = await turn({
        agent: agentId,
        session: sessionKey,
        prompt,
        signal,
        instructions: factoryResultInstructions,
        history: run.runtime === "lightweight" ? history : undefined,
      });
      conversations.set(sessionKey, [
        ...history,
        { role: "user", content: prompt },
        { role: "assistant", content: answer },
      ]);
      return answer;
    },
  });
  const state = load();
  if (outcome !== "review" || state.ticket.factoryRun?.state !== "complete")
    throw Error("FACTORY_NEEDS_ATTENTION");
  return {
    text: state.receipts.map((r) => r.name + "\n" + r.output).join("\n\n"),
  };
}

export async function execute(
  workspace,
  run,
  router,
  env,
  signal,
  startChild,
  computers,
) {
  // Use the immutable admission record for every step, including Factory handoffs.
  const sat =
    run.runtime === "lightweight" && run.feature !== "imagine"
      ? await createSatTools(
          workspace,
          run,
          env.SAT_AGENT_WORKSPACE || "./workspace",
          startChild,
          signal,
          run.feature === "chat" ? computers : undefined,
        )
      : undefined;
  const turn = (request) => {
    signal.throwIfAborted();
    return router.run(run.runtime, {
      ...request,
      ...(sat
        ? {
            toolkit: sat.toolkit,
            instructions: [sat.instructions, request.instructions]
              .filter(Boolean)
              .join("\n\n"),
          }
        : {}),
      signal: request.signal
        ? AbortSignal.any([signal, request.signal])
        : signal,
    });
  };
  const request = {
    agent: "main",
    session: "workspace:" + run.id,
    prompt: run.prompt,
  };
  switch (run.feature) {
    case "chat": {
      const rows = workspace.db
        .prepare(
          "SELECT prompt,result FROM runs WHERE feature='chat' AND status='complete' ORDER BY rowid DESC LIMIT 12",
        )
        .all();
      const history = rows.reverse().flatMap((r) => [
        { role: "user", content: r.prompt },
        { role: "assistant", content: r.result },
      ]);
      return { text: await turn({ ...request, history }) };
    }
    case "build": {
      const answer = await turn({
        ...request,
        instructions:
          "Build a single static HTML page for the user's brief. Return the complete HTML document only.",
      });
      const html = answer
        .replace(/^\s*`{3}(?:html)?\s*/i, "")
        .replace(/\s*`{3}\s*$/, "");
      if (!/<html[\s>]/i.test(html)) throw Error("BUILD_INVALID_HTML");
      const path = "build/" + run.id + "/index.html";
      let content;
      const built = await runBuildCopilotWorkspaceWrite({
        workspaceAgentId: "main",
        files: [{ path, content: html }],
        safeRelPath: (value) => {
          if (value !== path) throw Error("INVALID_PATH");
          return path;
        },
        writeSnapshot: async (files) => {
          content = files["workspace/" + path];
        },
      });
      if (!built.ok || !content) throw Error("BUILD_WRITE_FAILED");
      return { text: content };
    }
    case "factory":
      return runFactory(workspace, run, turn);
    case "imagine": {
      if (!env.OPENAI_API_KEY) throw Error("IMAGE_PROVIDER_NOT_CONFIGURED");
      const image = await generateOpenAiImage(
        {
          cred: { value: env.OPENAI_API_KEY },
          prompt: run.prompt,
          aspectRatio: "1:1",
        },
        {
          fetch: (url, init) =>
            fetch(url, {
              ...init,
              redirect: "error",
              signal: AbortSignal.timeout(180000),
            }),
          json: (response) => response.json(),
          download: async () => {
            throw Error("IMAGE_INLINE_REQUIRED");
          },
        },
      );
      if (
        !image.bytes
          .subarray(0, 8)
          .equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))
      )
        throw Error("IMAGE_FORMAT_UNSUPPORTED");
      return { text: "Generated image", image: image.bytes };
    }
  }
  throw Error("UNKNOWN_FEATURE");
}
