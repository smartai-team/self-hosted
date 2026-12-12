import { createHash } from "node:crypto";
import { agentOwnedOpenClawSessionKey } from "../openclaw/openClawSessionOwnership.js";

export const runtimeLabels = {
  openclaw: "OpenClaw",
  hermes: "Hermes Agent",
  lightweight: "Smart AI Team Lightweight",
} as const;

export type RuntimeId = keyof typeof runtimeLabels;
export type Message = { role: "user" | "assistant"; content: string };
export interface Turn {
  agent: string;
  session: string;
  prompt: string;
  history?: Message[];
  instructions?: string;
  signal?: AbortSignal;
}

export function isRuntimeId(value: unknown): value is RuntimeId {
  return typeof value === "string" && Object.hasOwn(runtimeLabels, value);
}

export function createRuntimeRouter(
  env: NodeJS.ProcessEnv,
  send: typeof fetch = fetch,
) {
  const connections = {
    openclaw: { base: env.OPENCLAW_BASE_URL, key: env.OPENCLAW_GATEWAY_TOKEN },
    hermes: { base: env.HERMES_BASE_URL, key: env.HERMES_API_KEY },
    lightweight: { base: "https://api.openai.com", key: env.OPENAI_API_KEY },
  };

  function configured(id: RuntimeId) {
    return Boolean(connections[id].base && connections[id].key);
  }

  async function run(id: RuntimeId, turn: Turn) {
    if (!configured(id)) throw new Error("RUNTIME_NOT_CONFIGURED");
    const { base, key } = connections[id];
    const headers: Record<string, string> = {
      "content-type": "application/json",
      authorization: "Bearer " + key,
    };
    let model: string;
    const input = turn.history?.length
      ? [...turn.history, { role: "user", content: turn.prompt }].map(
          (message) => ({ type: "message", ...message }),
        )
      : turn.prompt;
    if (id === "openclaw") {
      model = "openclaw/" + turn.agent;
      headers["x-openclaw-agent-id"] = turn.agent;
      headers["x-openclaw-session-key"] = agentOwnedOpenClawSessionKey(
        turn.agent,
        turn.session,
      );
    } else if (id === "hermes") {
      model = env.HERMES_API_MODEL || "hermes-agent";
      headers["x-hermes-session-key"] = createHash("sha256")
        .update(JSON.stringify([turn.agent, turn.session]))
        .digest("hex");
    } else {
      // The lightweight harness owns conversation state. Only the requested text
      // and recent workspace history go to the provider. No daemon or shell tools.
      model = env.SAT_LIGHTWEIGHT_MODEL || "gpt-4.1-mini";
    }
    const response = await send(new URL("/v1/responses", base), {
      method: "POST",
      headers,
      redirect: "error",
      body: JSON.stringify({
        model,
        input,
        stream: false,
        instructions: turn.instructions,
        ...(id === "lightweight" ? { store: false } : {}),
      }),
      signal: turn.signal
        ? AbortSignal.any([turn.signal, AbortSignal.timeout(120_000)])
        : AbortSignal.timeout(120_000),
    });
    if (!response.ok) throw new Error("RUNTIME_HTTP_" + response.status);
    const result = await response.json();
    if (result.status && result.status !== "completed")
      throw new Error("RUNTIME_RESULT_UNCONFIRMED");
    const messages = Array.isArray(result.output) ? result.output : [];
    const final = messages
      .filter((m: any) => m.type === "message" && m.role === "assistant")
      .at(-1);
    const text = final?.content
      ?.filter(
        (p: any) => p.type === "output_text" && typeof p.text === "string",
      )
      .map((p: any) => p.text)
      .join("\n")
      .trim();
    if (!text) throw new Error("RUNTIME_EMPTY_REPLY");
    return text as string;
  }
  return { configured, run };
}
