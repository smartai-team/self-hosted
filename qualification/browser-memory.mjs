import { once } from "node:events";
import { mkdtemp, rm, writeFile, readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import assert from "node:assert/strict";
import { startWorkspace } from "../app/server.mjs";
const { chromium } = await import(
  process.env.SAT_PLAYWRIGHT_MODULE || "playwright"
);
const dir = await mkdtemp(join(tmpdir(), "sat-recall-")),
  password = randomUUID(),
  send = globalThis.fetch;
let browser,
  server,
  round = 0;
try {
  globalThis.fetch = async (url, init) => {
    assert.equal(new URL(url).hostname, "api.anthropic.com");
    const body = JSON.parse(init.body);
    const messages = JSON.stringify(body.messages);
    if (++round === 2) {
      assert.match(messages, /Saved preferences/);
      assert.match(messages, /British spelling/);
      assert.doesNotMatch(messages, /initial reply/);
    }
    if (round === 3)
      assert.doesNotMatch(
        messages,
        /British spelling|Saved preferences|initial reply/,
      );
    if (round === 4) {
      assert.doesNotMatch(messages, /launch uses UTC/);
      assert.ok(!body.tools.some((t) => t.name === "sat_read_memory"));
    }
    if (round === 5) {
      assert.match(messages, /launch uses UTC/);
      assert.doesNotMatch(messages, /unrelated sample/);
      assert.ok(body.tools.some((t) => t.name === "sat_propose_memory"));
      return Response.json({
        stop_reason: "tool_use",
        content: [
          {
            type: "tool_use",
            id: "edit",
            name: "sat_propose_memory",
            input: { line: 2, replacement: "- The launch uses Pacific time." },
          },
        ],
      });
    }
    if (round === 7) {
      assert.match(messages, /launch uses Pacific/);
      assert.doesNotMatch(messages, /launch uses UTC/);
      assert.ok(!body.tools.some((t) => t.name === "sat_propose_memory"));
    }
    if (round === 8)
      assert.doesNotMatch(messages, /launch uses Pacific|launch uses UTC/);
    return Response.json({
      stop_reason: "end_turn",
      content: [
        {
          type: "text",
          text: round === 1 ? "initial reply" : "receipt " + round,
        },
      ],
    });
  };
  const mounted =
    "## Decisions\n- The launch uses UTC.\n- An unrelated sample.";
  await writeFile(join(dir, "MEMORY.md"), mounted);
  server = startWorkspace({
    SAT_AGENT_WORKSPACE: dir,
    SAT_DATA_DIR: dir,
    PORT: "0",
    SAT_OWNER_TOKEN: password,
    ANTHROPIC_API_KEY: "fixture",
  });
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  browser = await chromium.launch({
    executablePath: process.env.SAT_CHROME_PATH || undefined,
    headless: true,
  });
  const page = await browser.newPage({
    httpCredentials: { username: "owner", password, origin },
    viewport: { width: 390, height: 844 },
  });
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.setDefaultTimeout(9000);
  await page.goto(origin);
  await page.locator("#prompt").waitFor();
  assert.equal(await page.locator("#setup").isVisible(), false);
  await page.click("#memory-title");
  await page.selectOption("#memory-mode", "auto");
  await page.getByText("Updated.", { exact: false }).waitFor();
  async function chat(prompt, reply) {
    await page.fill("#prompt", prompt);
    await page.click("#submit");
    await page
      .locator("#detail pre")
      .getByText(reply, { exact: true })
      .waitFor();
  }
  await chat("I prefer British spelling.", "initial reply");
  await page.getByText("Saved to memory · Review").click();
  await page.reload();
  await page.click("#memory-title");
  await page
    .locator("#memory-list")
    .getByText("I prefer British spelling", { exact: true })
    .waitFor();
  await page.click("#memory-reset");
  await page.getByRole("button", { name: "Confirm", exact: true }).click();
  await page.getByText("Previous turns will no longer be included.").waitFor();
  await chat("How should the greeting read?", "receipt 2");
  await page.getByRole("button", { name: "Forget", exact: true }).click();
  await page.getByRole("button", { name: "Confirm", exact: true }).click();
  await page.getByText("Forgot this memory.").waitFor();
  await chat("Try again", "receipt 3");
  await page.click("#memory-import");
  await page.getByRole("button", { name: "Confirm", exact: true }).click();
  await page.getByText("Preview only.", { exact: false }).waitFor();
  assert.equal(await page.inputValue("#memory-markdown"), mounted);
  await page.click("#memory-write");
  await page.getByText("Saved MEMORY.md locally.", { exact: false }).waitFor();
  await chat("When is launch?", "receipt 4");
  await page.check("#memory-enabled");
  await page.getByText("Updated MEMORY.md access.", { exact: false }).waitFor();
  await page.check("#memory-suggest");
  await chat("Update launch to Pacific time", "receipt 6");
  await page
    .getByText("Review suggested MEMORY.md edit", { exact: true })
    .click();
  await page.locator("#memory-review").waitFor();
  assert.equal(await page.inputValue("#memory-markdown"), mounted);
  await page.click("#memory-accept");
  await page.getByText("Applied edit.", { exact: false }).waitFor();
  await page.reload();
  await page.click("#memory-title");
  assert.match(await page.inputValue("#memory-markdown"), /Pacific/);
  assert.equal(await readFile(join(dir, "MEMORY.md"), "utf8"), mounted);
  const download = page.waitForEvent("download");
  await page.click("#memory-download");
  const copy = await download;
  assert.equal(copy.suggestedFilename(), "MEMORY.md");
  assert.equal(
    await readFile(await copy.path(), "utf8"),
    mounted.replace("UTC", "Pacific time"),
  );
  await chat("Which launch zone?", "receipt 7");
  await page.click("#memory-clear");
  await page.getByRole("button", { name: "Confirm", exact: true }).click();
  await page.getByText("All memories forgotten.").waitFor();
  await chat("Which launch zone?", "receipt 8");
  assert.equal(round, 8);
  assert.deepEqual(errors, []);
  assert.equal(
    await page.evaluate(
      () => document.documentElement.scrollWidth > window.innerWidth,
    ),
    false,
  );
  console.log(
    "Passed mobile MEMORY.md import, opt-in, reviewed edits and automatic recall across reload and context reset, followed by forgetting without history replay.",
  );
} finally {
  globalThis.fetch = send;
  await browser?.close();
  if (server) await new Promise((r) => server.close(r));
  await rm(dir, { recursive: true, force: true });
}
