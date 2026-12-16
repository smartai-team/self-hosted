import { formInstructions } from "./build-records.mjs";
import { workspaceFiles } from "./workspace-files.mjs";
import { workspaceOperations, runOperation } from "./operations.mjs";
import { createSatTools } from "./sat-tools.mjs";
import { randomUUID } from "node:crypto";
import { factoryResultInstructions } from "../dist/factories/resultInstructions.js";
import {
  FactoryDefinitionSchema,
  matchesFactorySchedule,
  isRequiredFactoryStep,
} from "../dist/factories/factoryWorkflow.js";
import { executeFactoryTick } from "../dist/factories/execute.js";
import { generateOpenAiImage } from "../dist/imagine/openaiImage.js";
import { buildResult, pageInstructions, revisePage } from "./build.mjs";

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
    name: run.operation?.name ?? "Draft and review",
    objective: run.prompt.slice(0, 850),
    owner: "owner@workspace.local",
    agentMode: "single",
    agentId: "main",
    approvalLevel: "l1",
    steps: run.operation?.steps.map(step => ({
      id: randomUUID(), name: step.name, agentId: "main", instructions: "Act as " + step.agent + ". " + step.instructions,
    })) ?? [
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
  // Route by the immutable step ID, including retries and evaluation passes.
  // Never select a provider from generated text, a role name or a response.
  const models=new Map(factory.steps.map((s,i)=>[s.id,run.operation?.steps?.[i]?.agentModel]));
  const plan = run.operation?.steps?.length
    ? "\nSaved step instructions for context. Perform only the current step. Values supplied here are available inputs.\n" +
      JSON.stringify(run.operation.steps.map(({name,agent,instructions})=>({name,agent,instructions})))
    : "";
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
    runAgent: async ({ agentId, sessionKey, stepKey, prompt, signal }) => {
      const stepId=stepKey.split(":").at(-2);
      if(!models.has(stepId)&&!isRequiredFactoryStep(stepId))throw Error("FACTORY_STEP_UNAVAILABLE");
      const assignedModel=models.get(stepId);
      const runtime=assignedModel?"lightweight":run.runtime;
      prompt += plan;
      const historyKey=JSON.stringify([sessionKey,assignedModel]);
      const history = conversations.get(historyKey) || [];
      const answer = await turn({
        assignedModel,
        agent: agentId,
        session: sessionKey,
        prompt:runtime==="hermes" ? prompt+"\nReturn a JSON object with outcome, output, approved and a nonempty handoff to the next step. Report a blocker only if the work cannot proceed." : prompt,
        signal,
        factoryResult: true,
        instructions: factoryResultInstructions + " Provide a nonempty handoff for every completed step. Set approved to false unless instructed to approve.",
        history: runtime === "lightweight" ? history : undefined,
      });
      conversations.set(historyKey, [
        ...history,
        { role: "user", content: prompt },
        { role: "assistant", content: answer },
      ]);
      return answer;
    },
  });
  const state = load();
  if (outcome !== "review" || state.ticket.factoryRun?.state !== "complete")
    {
      const code=state.ticket.factoryRun?.error;
      console.warn(JSON.stringify({event:"factory_attention",run:run.id,runtime:run.runtime,
        steps:state.receipts.length,code:typeof code==="string" && /^[A-Z_]+$/.test(code)?code:"UNCONFIRMED"}));
      throw Error("FACTORY_NEEDS_ATTENTION");
    }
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
  grants={},
) {
  if (run.feature === "build" && run.operation?.buildBase)
    return revisePage(workspace, run, router, signal);
  if(grants.available&&!grants.available(run.operation))throw Error("AGENT_MODEL_UNAVAILABLE");
  // Use the immutable admission record for every step, including Factory handoffs.
  const sat =
    run.feature === "chat" || (run.feature === "build" && grants.project === true) || (run.runtime === "lightweight" && run.feature !== "imagine")
      ? await createSatTools(
          workspace,
          run,
          env.SAT_AGENT_WORKSPACE || "./workspace",
          startChild,
          signal,
          run.feature === "chat" ? computers : undefined,
          grants,
        )
      : undefined;
  const sharedGuidance = !sat && ["chat", "build", "factory"].includes(run.feature)
    ? await workspaceFiles(env.SAT_AGENT_WORKSPACE || "./workspace").guidance() : "";
  const turn = ({assignedModel,...request}) => {
    signal.throwIfAborted();
    const extra=assignedModel?.startsWith("extra/");
    const selected=extra ? grants.extraAgents :
      assignedModel&&!assignedModel.startsWith("chatgpt/")?grants.apiAgents:router;
    if(!selected)throw Error("AGENT_MODEL_UNAVAILABLE");
    return selected.run(assignedModel?"lightweight":run.runtime, {
      ...request,
      // A pre-picker workspace used OpenAI. Never switch its old schedule or
      // in-flight chat to another provider just because a key was removed.
      modelId: assignedModel?.replace(/^extra\//,"") ?? run.modelId ?? (run.runtime==="lightweight"?"openai/"+(env.SAT_LIGHTWEIGHT_MODEL||"gpt-4.1-mini").replace(/^openai\//,""):undefined),
      ...(sat
        ? {
            toolkit: sat.toolkit,
            instructions: [sat.instructions, request.instructions]
              .filter(Boolean)
              .join("\n\n"),
          }
        : sharedGuidance ? { instructions: [sharedGuidance, request.instructions].filter(Boolean).join("\n\n") } : {}),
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
      const root = env.SAT_AGENT_WORKSPACE || "./workspace";
      const [first, ...lines] = run.prompt.split("\n");
      const command = /^\/(run|artifact|file|files)\s+(.+)$/.exec(first.trim());
      if (command) {
        const [, name, argument] = command;
        if (name === "file" || name === "files") {
          const files = workspaceFiles(root);
          return { text: name === "file" ? (await files.read(argument)).text :
            (await files.list(argument)).entries.map(entry => entry.name).join("\n") };
        }
        if (!startChild) throw Error("CHAT_ACTION_PERMISSION_REQUIRED");
        const brief = lines.join("\n").trim();
        if (!brief) throw Error("BRIEF_REQUIRED_ON_NEXT_LINE");
        const work = workspaceOperations(workspace.db);
        if (name === "artifact") {
          if (argument.length > 64) throw Error("ARTIFACT_NAME_TOO_LONG");
          const text = await turn({ ...request, prompt: brief, instructions: "Write the requested text artifact. Return its contents." });
          signal.throwIfAborted();
          if (text.length > 24000) throw Error("ARTIFACT_TOO_LARGE");
          const entry = work.save(randomUUID(), 0, { kind: "artifact", name: argument, body: text, published: false });
          return { text: "Saved draft artifact “" + entry.name + "” (" + entry.id + ")." };
        }
        const candidates = work.list().filter(e => (e.id === argument || e.name === argument) && work.runnable(e));
        if (candidates.length !== 1) throw Error(candidates.length ? "AMBIGUOUS_OPERATION_NAME" : "OPERATION_UNAVAILABLE");
        const op = candidates[0];
        const child = startChild(op.kind, brief, op);
        return { text: "Started " + op.name + " (" + child.id + "). Follow it in Recent runs." };
      }
      // Handle narrow, explicit owner commands through the same audited tools
      // as chat. The child still runs on the selected engine. Never infer an
      // action from history, a model answer, file text, or a slash command.
      const requestText = run.prompt.trim().replace(/^please\s+/i, "");
      const ids = requestText.match(/\b[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}\b/gi) || [];
      if (!startChild && ids.length === 1 && /\bfactory\b/i.test(requestText) &&
          /\b(?:steps?|results?|receipts?|handoffs?)\b/i.test(requestText) &&
          /^(?:what|show|read|list|check|tell me)\b/i.test(requestText)) {
        const id = ids[0].toLowerCase();
        const result = await sat.toolkit.invoke("sat_factory_receipts", {id});
        return {text: sat.receipts.get(id) ?? "No saved Factory steps yet. Status " + result.status};
      }
      if (startChild && requestText.length <= 6000 && !/[?\n]/.test(requestText) &&
          !/\b(?:if|unless|before|after|instead|later|wait|without|not|never|stop|cancel|don't|don’t|publish|schedule|send|also|then|approval|example|sat_\w+)\b/i.test(requestText)) {
        const saved = /^(?:run|start|launch) (?:the )?saved factory (?:named |called )?(.+?) (?:to |with (?:the )?brief[: ]+)(.+)$/i.exec(requestText);
        const image = /^(?:generate|create|draw|make) (?:me )?(?:a|an|one|1) (?:new )?(?:image|illustration|picture|icon|logo|photo)\b[\s.,:]+\S/i.test(requestText);
        const build = /^(?:build|create) (?:me )?(?:a|an|one) (?:static |simple |new )?(?:web ?page|landing page|website|html page)\b[\s.,:]+\S/i.test(requestText);
        if (saved || image || build) {
          let child;
          if (saved) {
            const name = saved[1].trim().replace(/^["“]|["”]$/g, "").toLowerCase();
            const matches = workspaceOperations(workspace.db).list().filter(
              op => op.kind === "factory" && op.name.toLowerCase() === name);
            if (matches.length !== 1)
              return {text: "I couldn't find one matching saved Factory. Check its name in Work & automations. No run was started."};
            child = await sat.toolkit.invoke("sat_run_operation", {id:matches[0].id, brief:saved[2]});
          } else {
            child = await sat.toolkit.invoke("sat_start_run", {feature:image ? "imagine" : "build", brief:requestText});
          }
          return {text: "Started " + child.id + ". Follow progress and check the result in Recent runs."};
        }
      }
      const rows = workspace.db
        .prepare(
          "SELECT prompt,result FROM runs WHERE feature='chat' AND status='complete' AND runtime=? AND modelId IS ? AND rowid>? ORDER BY rowid DESC LIMIT 12",
        )
        .all(run.runtime,run.modelId??null,grants.recall?.cutoff??0);
      const history = rows.reverse().flatMap((r) => [
        { role: "user", content: r.prompt },
        { role: "assistant", content: r.result },
      ]);
      // Use user-level context. Saved preferences can never activate a write tool.
      if(grants.recall?.context)history.unshift({role:"user",content:grants.recall.context});
      const answer = await turn({ ...request, history: sat.standaloneDraft ? [] : history });
      // Render the actual tool evidence with the summary, even when an
      // engine only repeats a reference or omits the step names.
      return { text: [answer, ...sat.receipts.values()].join("\n\n") };
    }
    case "build": {
      if (sat?.projectPreview) {
        await turn({
          ...request,
          instructions: "Build a responsive, accessible static page in saved project files. Use separate HTML and CSS. Include </head> and omit scripts, links to assets, navigation and submissions. Verify the files. Finish with sat_prepare_preview using the saved HTML and ordered CSS revisions. After it succeeds, respond briefly. Only the prepared page will be displayed." + formInstructions,
        });
        signal.throwIfAborted();
        return { text: sat.projectPreview() };
      }
      const answer = await turn({
        ...request,
        instructions: pageInstructions,
      });
      return { text: await buildResult(run.id, answer) };
    }
    case "sms":
    case "connector":
    case "workflow":
    case "delegation":
    case "pulse":
    case "skill":
      return runOperation(workspace, run, turn, env.SAT_AGENT_WORKSPACE || "./workspace", env, signal);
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
