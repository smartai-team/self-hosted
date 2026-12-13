// Optional local UI smoke. No provider calls, network credentials or customer data.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { once } from "node:events";
import { startWorkspace } from "../app/server.mjs";
const { chromium } = await import(
  process.env.SAT_PLAYWRIGHT_MODULE || "playwright"
);
const dir = await mkdtemp(join(tmpdir(), "sat-ui-")),
  password = randomUUID();
const originalFetch = globalThis.fetch;
let calls = 0;
globalThis.fetch = async (url, init) => {
  assert.equal(new URL(url).hostname, "api.openai.com");
  const body = JSON.parse(init.body);
  const result = () => JSON.parse(body.input.at(-1).output);
  const call = (name, args) => ({
    type: "function_call",
    name,
    arguments: JSON.stringify(args),
    call_id: randomUUID(),
  });
  const responses = [
    () =>
      call("sat_draft_artifact", {
        name: "Review me",
        body: "Visible after approval",
      }),
    () =>
      call("sat_publish_artifact", {
        id: result().id,
        revision: result().revision,
      }),
    () => call("sat_list_work", { offset: 0 }),
    () =>
      call("sat_create_schedule", {
        operation: result().find((x) => x.kind === "pulse").id,
        minutes: 45,
        brief: "Check work",
      }),
    () => ({
      type: "message",
      role: "assistant",
      content: [{ type: "output_text", text: "Review both changes." }],
    }),
  ];
  return Response.json({ status: "completed", output: [responses[calls++]()] });
};
const server = startWorkspace({
  PORT: "0",
  SAT_OWNER_TOKEN: password,
  SAT_DATA_DIR: dir,
  OPENAI_API_KEY: "fixture",
});
let browser;
try {
  await once(server, "listening");
  const base = "http://127.0.0.1:" + server.address().port;
  browser = await chromium.launch({
    executablePath: process.env.SAT_CHROME_PATH || undefined,
    headless: true,
  });
  const page = await browser.newPage({
    httpCredentials: { username: "owner", password },
  });
  await page.goto(base);
  await page.locator('input[value="lightweight"]').check();
  await page.getByRole("button", { name: "Save runtime" }).click();
  await page.getByRole("link", { name: "Work & automations" }).click();
  await page.locator("#name").fill("Review draft");
  await page.locator("#body").fill("Check the facts");
  await page.getByRole("button", { name: "Save", exact: true }).click();
  const task = page.locator("article").filter({ hasText: "Review draft" });
  await task.getByText("Review draft · open", { exact: true }).waitFor();
  await task.getByRole("button", { name: "Edit" }).click();
  await page.locator("#task-state").selectOption("done");
  await page.getByRole("button", { name: "Save", exact: true }).click();
  await task.getByText("Review draft · done").waitFor();
  await page.locator("#kind").selectOption("artifact");
  await page.locator("#name").fill("Brief");
  await page.locator("#body").fill("Published proof");
  await page.locator("#published").check();
  await page.getByRole("button", { name: "Save", exact: true }).click();
  const link = page.getByRole("link", { name: "Public artifact" });
  await link.waitFor();
  const guest = await browser.newPage();
  await guest.goto(new URL(await link.getAttribute("href"), base).href);
  assert.equal(
    (await guest.locator("body").innerText()).trim(),
    "Published proof",
  );
  await page.locator("#kind").selectOption("pulse");
  await page.locator("#name").fill("Morning check");
  await page.locator("#body").fill("Review work");
  await page.getByRole("button", { name: "Save", exact: true }).click();
  const pulse = page.locator("article").filter({ hasText: "Morning check" });
  await pulse.locator("textarea").fill("Workspace summary");
  await pulse.locator('input[type="number"]').fill("60");
  await pulse.getByRole("button", { name: "Start recurring schedule" }).click();
  await page.getByRole("dialog").getByRole("button",{name:"Confirm"}).click();
  await page.getByRole("button", { name: "Stop schedule" }).click();
  await page
    .getByRole("button", { name: "Stop schedule" })
    .waitFor({ state: "detached" });
  await page.goto(base);
  await page.locator("#allow-actions").check();
  await page
    .locator("#prompt")
    .fill("Prepare an artifact, request approval to publish it and schedule the pulse");
  await page.locator("#submit").click();
  await page.getByText("Review both changes.").waitFor();
  await page.getByText(/Anyone with the link/).waitFor();
  await page.getByRole("button", { name: "Publish publicly" }).click();
  const published = page.getByRole("link", { name: "Open public link" });
  await published.waitFor();
  await guest.goto(new URL(await published.getAttribute("href"), base).href);
  assert.equal(
    (await guest.locator("body").innerText()).trim(),
    "Visible after approval",
  );
  await page.getByRole("button", { name: "Approve schedule" }).click();
  await page.getByText("Schedule Morning check · approved").waitFor();
  await page.goto(base + "/operations");
  await page.getByRole("button", { name: "Stop schedule" }).click();
  await page
    .getByRole("button", { name: "Stop schedule" })
    .waitFor({ state: "detached" });
  assert.equal(calls, 5);
  console.log(
    "Passed chat approvals, guest publication and recurring schedule in Chromium.",
  );
  console.log(
    "Passed owner setup, task edit, public artifact read and pulse schedule/stop in Chromium.",
  );
} finally {
  globalThis.fetch = originalFetch;
  await browser?.close();
  await new Promise((resolve) => server.close(resolve));
  await rm(dir, { recursive: true, force: true });
}
