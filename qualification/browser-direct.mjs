// Simulate ONLY the model transport. Exercise owner authentication, UI, durable runs,
// real WebAssembly execution and negative access checks without keys or model spend.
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
const dir = await mkdtemp(join(tmpdir(), "sat-direct-"));
const password = randomUUID();
const send = globalThis.fetch;
let browser,
  server,
  round = 0;
try {
  globalThis.fetch = async (url, init) => {
    assert.equal(new URL(url).hostname, "api.anthropic.com");
    const body = JSON.parse(init.body);
    assert.equal(body.model, "claude-sonnet-5-5");
    const enabled = body.tools.some((tool) => tool.name === "sat_run_code");
    if (++round === 1) {
      assert.ok(enabled);
      return Response.json({
        stop_reason: "tool_use",
        content: [
          {
            type: "tool_use",
            name: "sat_run_code",
            id: "qa",
            input: {
              language: "python",
              code: "print(sum([4,8,16]))",
              files: [],
            },
          },
        ],
      });
    }
    if (round === 2)
      assert.equal(
        JSON.parse(body.messages.at(-1).content[0].content).stdout.trim(),
        "28",
      );
    if (round === 3) assert.equal(enabled, false);
    return Response.json({
      stop_reason: "end_turn",
      content: [
        {
          type: "text",
          text: round === 2 ? "Calculated 28" : "Permission cleared",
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
  });
  page.setDefaultTimeout(9000);
  await page.goto(origin);
  await page.check('input[value="lightweight"]');
  await page.selectOption("#direct-model", "anthropic/claude-sonnet-5-5");
  await page.click("#save");
  await page.check("#allow-project");
  await page.fill("#prompt", "Run a calculation");
  await page.click("#submit");
  await page.getByText("Calculated 28", { exact: true }).waitFor();
  assert.equal(await page.isChecked("#allow-project"), false);
  await page.fill("#prompt", "Can you run code?");
  await page.click("#submit");
  await page.getByText("Permission cleared", { exact: true }).waitFor();
  await page.click("#project-browser summary");
  await page.fill("#file-path", "memory/check.md");
  await page.fill("#file-content", "Persistent QA note");
  await page.click("#file-save");
  await page.locator("#file-status").getByText("Saved").waitFor();
  await page.reload();
  await page.click("#project-browser summary");
  await page.selectOption("#file-select", "memory/check.md");
  await page.waitForFunction(
    () =>
      document.querySelector("#file-content").value === "Persistent QA note",
  );
  await page.goto(origin + "/connectors");
  await page.getByLabel("Search connectors").fill("gmail");
  await page.getByText("1 of 131 catalog entries").waitFor();
  assert.equal(round, 3);
  console.log(
    "Passed direct picker, real Python via simulated Claude, permission reset, project persistence and catalog search.",
  );
} finally {
  globalThis.fetch = send;
  await browser?.close();
  if (server) await new Promise((r) => server.close(r));
  await rm(dir, { recursive: true, force: true });
}
