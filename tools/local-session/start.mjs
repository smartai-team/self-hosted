import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { executable, login, signedIn, terminal, streamReply, chatOptions } from "./client.mjs";
import { createPanel } from "./server.mjs";

if (!process.stdin.isTTY || !process.stdout.isTTY || process.platform === "win32") {
  console.error("Start directly from Terminal on macOS or Linux.");
  process.exit(1);
}
const binary = await executable("claude");
const python = await executable("python3");
const api = process.argv[2] === "--api";
if (process.argv.length !== (api ? 3 : 2)) throw new Error("Usage: node start.mjs [--api]");
const key = api ? process.env.ANTHROPIC_API_KEY : undefined;
if (api) chatOptions(binary, "", key, new AbortController());
const panel = createPanel({
  api,
  status: () => signedIn(binary),
  login: () => login(binary),
  terminal: () => terminal(python, binary),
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
console.log("This tab can operate Claude Code with your permissions in", process.cwd());
console.log("Open this private link in a trusted browser within three minutes. Never share it.");
console.log(await panel.listen());
