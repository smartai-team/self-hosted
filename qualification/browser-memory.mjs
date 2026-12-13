import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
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
  server = startWorkspace({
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
  await page.check('input[value="lightweight"]');
  await page.click("#save");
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
  assert.equal(round, 3);
  assert.deepEqual(errors, []);
  assert.equal(
    await page.evaluate(
      () => document.documentElement.scrollWidth > window.innerWidth,
    ),
    false,
  );
  console.log(
    "Passed mobile automatic recall across reload and context reset, followed by forgetting without history replay.",
  );
} finally {
  globalThis.fetch = send;
  await browser?.close();
  if (server) await new Promise((r) => server.close(r));
  await rm(dir, { recursive: true, force: true });
}
