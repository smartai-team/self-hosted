// Upgrade only a pristine SAT template. Never widen a customized policy.
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { isDeepStrictEqual } from "node:util";
import { randomUUID } from "node:crypto";
import { pathToFileURL } from "node:url";

export function initialize(path, template, model, catalog) {
  const next = JSON.parse(readFileSync(template, "utf8"));
  if (model === "sat/owner-plan") {
    // SAT sends a bounded, authorized client tool list. Keep those exact
    // function names visible through the ChatGPT plan adapter.
    next.tools.toolSearch = false;
    next.agents.defaults.model.primary = model;
    next.models = {mode:"replace", providers:{sat:{
      baseUrl:"http://workspace:3780/internal/plan/openclaw/v1",
      apiKey:"${SAT_PLAN_KEY}", api:"openai-completions",
      models:[{id:"owner-plan", name:"ChatGPT plan"}],
    }}};
  } else if (model && model !== next.agents.defaults.model.primary) {
    if (!catalog?.includes(model)) throw Error("Unknown gateway model");
    next.agents.defaults.model.primary = model;
    const [provider, id] = model.split("/");
    // These two providers are external plugins in this release. Use the
    // documented OpenAI-compatible endpoint with the owner's own key.
    const custom = {
      moonshot: ["https://api.moonshot.ai/v1", "MOONSHOT_API_KEY"],
      zai: ["https://api.z.ai/api/paas/v4", "ZAI_API_KEY"],
    }[provider];
    if (custom) next.models = { mode: "merge", providers: {
      [provider]: { baseUrl: custom[0], apiKey: "${" + custom[1] + "}",
        api: "openai-completions", models: [{id, name:id}] },
    }};
  }
  let previous;
  try {
    previous = readFileSync(path, "utf8");
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  if (previous !== undefined) {
    let current;
    try {
      current = JSON.parse(previous);
    } catch {
      return "custom";
    }
    if (isDeepStrictEqual(current, next)) return "current";
    const old = structuredClone(next);
    old.tools.allow = ["read"];
    const projectStock=structuredClone(next);
    projectStock.tools.allow=projectStock.tools.allow.filter(name=>!["sat_read_lines", "sat_search_project", "sat_apply_patch", "sat_verify_project", "sat_prepare_preview"].includes(name));
    const previousStock=structuredClone(projectStock);
    previousStock.tools.allow=previousStock.tools.allow.filter(name=>!["sat_project_files","sat_read_project","sat_save_file","sat_run_code","sat_install_module"].includes(name));
    if (!isDeepStrictEqual(current, old)&&!isDeepStrictEqual(current,projectStock)&&!isDeepStrictEqual(current,previousStock)) return "custom";
  }
  const temporary = path + "." + randomUUID();
  writeFileSync(temporary, JSON.stringify(next, null, 2) + "\n", {
    flag: "wx",
    mode: 0o600,
  });
  renameSync(temporary, path);
  return previous === undefined ? "new" : "upgraded";
}
if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const provider = process.env.SAT_GATEWAY_MODEL?.split("/")[0] || "openai";
  const name = {openai:"OPENAI",google:"GEMINI",anthropic:"ANTHROPIC",moonshot:"MOONSHOT",
    xai:"XAI",zai:"ZAI",openrouter:"OPENROUTER"}[provider];
  if (process.env.SAT_GATEWAY_MODEL==="sat/owner-plan") {
    if (!/^[a-f0-9]{64}$/.test(process.env.SAT_PLAN_KEY || "")) throw Error("Missing plan connection");
  } else if(!name || !process.env[name+"_API_KEY"]?.trim()) throw Error("Missing gateway API key");
  const result = initialize(
    process.env.OPENCLAW_CONFIG_PATH,
    "/etc/sat/openclaw.json",
    process.env.SAT_GATEWAY_MODEL,
    JSON.parse(readFileSync("/etc/sat/chat-models.json", "utf8")),
  );
  if (result === "custom" && process.env.SAT_GATEWAY_MODEL !== "openai/gpt-4.1-mini")
    throw Error("Custom gateway policy preserved. Check the configured model before startup.");
  if (result === "custom")
    console.warn(
      "Custom configuration preserved. Review the SAT client tool allowlist.",
    );
}
