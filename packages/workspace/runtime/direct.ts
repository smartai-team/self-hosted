import { catalog } from "./catalog.js";

// The browser selects a public ID. It cannot supply an endpoint, auth header or credential name.
const providers: Record<string, [string, string]> = {
  openai: ["OPENAI_API_KEY", "https://api.openai.com/v1/responses"],
  openrouter: ["OPENROUTER_API_KEY", "https://openrouter.ai/api/v1/chat/completions"],
  google: [
    "GEMINI_API_KEY",
    "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
  ],
  anthropic: ["ANTHROPIC_API_KEY", "https://api.anthropic.com/v1/messages"],
  xai: ["XAI_API_KEY", "https://api.x.ai/v1/chat/completions"],
  moonshot: ["MOONSHOT_API_KEY", "https://api.moonshot.ai/v1/chat/completions"],
  zai: ["ZAI_API_KEY", "https://api.z.ai/api/paas/v4/chat/completions"],
};
export function availableModels(env: NodeJS.ProcessEnv) {
  const custom = env.SAT_LIGHTWEIGHT_MODEL || "gpt-4.1-mini";
  const preferred = custom.includes("/") ? custom : "openai/" + custom;
  const list = [...catalog];
  if (
    /^openai\/[a-zA-Z0-9._-]{1,120}$/.test(preferred) &&
    !list.includes(preferred)
  )
    list.push(preferred);
  const models = list.map((id) => ({
    id,
    configured: !!env[providers[id.split("/")[0]][0]]?.trim(),
  }));
  const initial =
    models.find((m) => m.id === preferred && m.configured) ??
    models.find((m) => m.configured);
  return { models, initial: initial?.id };
}

export function resolveDirect(env: NodeJS.ProcessEnv, requested?: string) {
  const { models, initial } = availableModels(env);
  const id = requested ?? initial;
  if (!id || !models.some((m) => m.id === id && m.configured))
    throw Error("RUNTIME_NOT_CONFIGURED");
  const provider = id.split("/", 1)[0];
  const model = id.slice(provider.length + 1);
  const [variable, url] = providers[provider];
  return { provider, model, url, key: env[variable]! };
}

// Keep the provider's original assistant message for multi-round tool calls.
// Some include required reasoning/signature blocks. Never persist these or log provider bodies.
export async function directRound(
  target: ReturnType<typeof resolveDirect>,
  send: typeof fetch,
  request: any,
  signal: AbortSignal,
) {
  const { provider, model, key, url } = target;
  const claude = provider === "anthropic";
  const headers: Record<string, string> = {
    "content-type": "application/json",
  };
  if (claude) {
    headers["x-api-key"] = key;
    headers["anthropic-version"] = "2023-06-01";
  } else headers.authorization = "Bearer " + key;
  const messages: any[] = [];
  let system = request.instructions || "";
  if (request.text?.format)
    system +=
      "\nReturn only JSON conforming to this schema: " +
      JSON.stringify(request.text.format.schema);
  if (system && !claude) messages.push({ role: "system", content: system });
  const items =
    typeof request.input === "string"
      ? [{ role: "user", content: request.input }]
      : request.input;
  for (const item of items) {
    if (item.type === "function_call_output") {
      if (!claude)
        messages.push({
          role: "tool",
          tool_call_id: item.call_id,
          content: item.output,
        });
      else {
        const block = {
          type: "tool_result",
          tool_use_id: item.call_id,
          content: item.output,
        };
        const last = messages.at(-1);
        if (last?.role === "user" && last.content[0]?.type === "tool_result")
          last.content.push(block);
        else messages.push({ role: "user", content: [block] });
      }
    } else if (item.type === "function_call") {
      if (item.original) messages.push(item.original);
    } else {
      const content = Array.isArray(item.content)
        ? item.content.map((p: any) => {
            if (p.type === "input_text") return { type: "text", text: p.text };
            if (
              p.type !== "input_image" ||
              !p.image_url.startsWith("data:image/jpeg;base64,")
            )
              throw Error("INVALID_MEDIA");
            return claude
              ? {
                  type: "image",
                  source: {
                    type: "base64",
                    media_type: "image/jpeg",
                    data: p.image_url.split(",")[1],
                  },
                }
              : { type: "image_url", image_url: { url: p.image_url } };
          })
        : item.content;
      messages.push({ role: item.role, content });
    }
  }
  const body: any = { model, messages, stream: false };
  if (claude) {
    body.max_tokens = 8192;
    if (system) body.system = system;
  }
  if (request.tools?.length) {
    body.tools = request.tools.map(({ name, description, parameters }: any) =>
      claude
        ? { name, description, input_schema: parameters }
        : { type: "function", function: { name, description, parameters } },
    );
    if (request.tool_choice)
      body.tool_choice = claude
        ? { type: "tool", name: request.tool_choice.name }
        : { type: "function", function: { name: request.tool_choice.name } };
  }
  const response = await send(new URL(url), {
    method: "POST",
    redirect: "error",
    headers,
    body: JSON.stringify(body),
    signal,
  });
  if (!response.ok) throw Error("RUNTIME_HTTP_" + response.status);
  const data = await response.json();
  const choice = data.choices?.[0];
  if (
    !(claude
      ? ["end_turn", "tool_use"].includes(data.stop_reason)
      : ["stop", "tool_calls"].includes(choice?.finish_reason))
  )
    throw Error("RUNTIME_RESULT_UNCONFIRMED");
  const original = claude
    ? { role: "assistant", content: data.content }
    : choice.message;
  if (original.role !== "assistant") throw Error("INVALID_PROVIDER_REPLY");
  const calls = claude
    ? data.content
        .filter((x: any) => x.type === "tool_use")
        .map((x: any) => ({
          id: x.id,
          function: { name: x.name, arguments: JSON.stringify(x.input) },
        }))
    : (original.tool_calls ?? []);
  if (
    !Array.isArray(calls) ||
    calls.some(
      (c: any) =>
        !c.id ||
        typeof c.function?.name !== "string" ||
        typeof c.function?.arguments !== "string",
    )
  )
    throw Error("INVALID_TOOL_CALL");
  if (calls.length)
    return {
      usage: data.usage,
      output: calls.map((c: any, i: number) => ({
        type: "function_call",
        name: c.function.name,
        arguments: c.function.arguments,
        call_id: c.id,
        ...(i === 0 ? { original } : {}),
      })),
    };
  const text = claude
    ? data.content
        .filter((x: any) => x.type === "text")
        .map((x: any) => x.text)
        .join("\n")
    : original.content;
  if (typeof text !== "string") throw Error("RUNTIME_EMPTY_REPLY");
  return {
    usage: data.usage,
    output: [
      {
        type: "message",
        role: "assistant",
        content: [{ type: "output_text", text }],
      },
    ],
  };
}
