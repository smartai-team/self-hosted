import { spawn, execFile } from "node:child_process";
import { promisify } from "node:util";
import { constants } from "node:fs";
import { access, realpath } from "node:fs/promises";
import { delimiter, isAbsolute, join } from "node:path";
import { fileURLToPath } from "node:url";

// Resolve once from the operator's shell. No browser-supplied commands, paths,
// auth codes, flags, provider settings or workspace credentials.
export async function executable(name) {
  for (const dir of process.env.PATH.split(delimiter)) {
    if (!isAbsolute(dir)) continue;
    try {
      const path = await realpath(join(dir, name));
      await access(path, constants.X_OK);
      return path;
    } catch { /* continue searching PATH */ }
  }
  throw new Error("Required executable missing: " + name);
}

// CLI account state remains in the official user configuration. Do not
// automatically lend the child unrelated shell credentials or the SAT checkout.
export function localOptions(directory, source = process.env) {
  const names = ["HOME","USER","LOGNAME","PATH","LANG","LC_ALL","TMPDIR","SHELL",
    "DISPLAY","WAYLAND_DISPLAY","XDG_RUNTIME_DIR","DBUS_SESSION_BUS_ADDRESS"];
  const env = Object.fromEntries(names.filter(k => source[k]).map(k => [k, source[k]]));
  return {cwd: directory, env};
}

export async function signedIn(binary, directory) {
  try {
    const result = await promisify(execFile)(binary, ["auth", "status", "--json"], {
      ...localOptions(directory), timeout: 15_000, maxBuffer: 65536,
    });
    return JSON.parse(result.stdout).loggedIn === true;
  } catch (error) {
    if (error.code === 1) return false;
    throw new Error("Cannot check local client status");
  }
}

export function login(binary, directory) {
  // The CLI controls the browser and any manual steps, directly on the tty.
  const child = spawn(binary, ["auth", "login"], { ...localOptions(directory), stdio: "inherit" });
  return { child, done: new Promise((resolve, reject) => {
    child.once("error", reject);
    child.once("exit", code => code === 0 ? resolve() : reject(new Error("Login cancelled")));
  }) };
}

export function terminal(python, binary, directory) {
  return spawn(python, ["-I", "-B", fileURLToPath(new URL("./terminal.py", import.meta.url)), binary], {
    ...localOptions(directory), stdio: ["pipe", "pipe", "ignore", "pipe"],
  });
}

// The SDK is for an explicitly selected user-owned API account. Never route
// a subscription or silently fall back to cached credentials on key failure.
export function chatOptions(binary, directory, key, abortController) {
  if (!/^sk-ant-api[\w-]+$/.test(key ?? "")) throw new Error("API key required");
  return {
    pathToClaudeCodeExecutable: binary, cwd: directory,
    env: { PATH: process.env.PATH, HOME: directory, CLAUDE_CONFIG_DIR: directory,
      ANTHROPIC_API_KEY: key, DISABLE_TELEMETRY: "1" },
    abortController, permissionMode: "dontAsk", tools: [], plugins: [],
    settingSources: [], strictMcpConfig: true, mcpServers: {}, persistSession: false,
    includePartialMessages: true, maxTurns: 1, extraArgs: { bare: null },
  };
}

export async function streamReply(query, options, prompt, send) {
  const stream = query({prompt, options});
  let text = "";
  try {
    for await (const message of stream) {
      if (message.type === "stream_event" && message.event.type === "content_block_delta"
          && message.event.delta.type === "text_delta") {
        const part = message.event.delta.text;
        if (text.length + part.length > 200000) throw new Error("Output limit");
        text += part;
        send({delta: part});
      }
      if (message.type === "result") {
        if (message.subtype !== "success" || message.is_error || !message.result?.trim()
            || message.result.length > 200000) throw new Error("No verified result");
        send({result: message.result});
        return;
      }
    }
    throw new Error("Interrupted");
  } finally {
    stream.close?.();
  }
}
