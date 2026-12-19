import { createInterface } from "node:readline/promises";
import { mkdir, mkdtemp, rm, lstat, realpath } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { executable, localOptions, login, signedIn, terminal, streamReply, chatOptions } from "./client.mjs";
import { createPanel } from "./server.mjs";

if (!process.stdin.isTTY || !process.stdout.isTTY || process.platform === "win32") {
  console.error("Start directly from Terminal on macOS or Linux.");
  process.exit(1);
}
const binary = await executable("claude");
const python = await executable("python3");
const api = process.argv[2] === "--api";
const native = process.argv[2] === "--native";
if (process.argv.length !== (native ? 4 : api ? 3 : 2)) {
  throw new Error("Usage: node start.mjs [--api | --native console|bedrock|vertex|foundry]");
}
const provider = native ? process.argv[3] : "default";
const key = api ? process.env.ANTHROPIC_API_KEY : undefined;
if (api) chatOptions(binary, "", key, new AbortController());
const directory = join(await realpath(homedir()), ".sat-local-project");
await mkdir(directory, {mode:0o700, recursive:true});
const folder = await lstat(directory);
if (!folder.isDirectory() || folder.uid !== process.getuid() || (folder.mode & 0o077)) {
  throw new Error("Use a private local project folder owned by your account.");
}
localOptions(directory, process.env, provider);
if (native) console.log("Native client provider:", provider, "– check your provider account and charges before use.");
const panel = createPanel({
  provider,
  async confirm(challenge, signal) {
    const consoleInput = createInterface({input:process.stdin, output:process.stdout});
    try {
      const answer = await consoleInput.question("Confirm only your own tab. Type the number shown there or press Return to cancel: ", {signal});
      return answer.trim() === challenge;
    } finally { consoleInput.close(); }
  },
  api,
  status: () => signedIn(binary, directory, provider),
  login: () => login(binary, directory, provider),
  terminal: () => terminal(python, binary, directory, provider),
  async ask(prompt, abort, send) {
    const {query} = await import("@anthropic-ai/claude-agent-sdk");
    const dir = await mkdtemp(join(tmpdir(), "local-client-"));
    try {
      await streamReply(query, chatOptions(binary, dir, key, abort), prompt, send);
    } finally {
      await rm(dir, {recursive:true, force:true});
    }
  },
});
process.once("SIGINT", panel.close);
process.once("SIGTERM", panel.close);
console.log("This tab can operate Claude Code with your permissions in", directory);
console.log("Open this private link in a trusted browser within three minutes. Never share it.");
console.log(await panel.listen());
