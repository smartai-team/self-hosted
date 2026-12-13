// Exercise the actual extension panel, isolated injection and pairing logic
// against one disposable loopback page. Use a local Chromium with extension support.
// Run with node qualification/browser-computer.mjs. Set SAT_PLAYWRIGHT_MODULE
// and SAT_CHROME_PATH when using separate Playwright and Chromium installations.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { once } from "node:events";
import {
  copyFile,
  mkdir,
  mkdtemp,
  readFile,
  realpath,
  rm,
  writeFile,
} from "node:fs/promises";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { computerSessions } from "../app/computer.mjs";

const { chromium } = await import(
  process.env.SAT_PLAYWRIGHT_MODULE || "playwright"
);
const root = await realpath(await mkdtemp(join(tmpdir(), "sat-computer-")));
const extension = join(root, "extension");
const plans = [];
const sessions = computerSessions({
  configured: () => true,
  async run(_, { prompt }) {
    const view = JSON.parse(prompt);
    plans.push(view);
    const target = view.elements.find((el) => el.label === "Send");
    return JSON.stringify(
      target ? { kind: "press", target: target.id } : { kind: "scroll" },
    );
  },
});
const { token } = sessions.pair("browser");
const fixture = `<!doctype html><style>
body { height: 3000px; margin: 0 }
button { position:absolute; top: 1560px }
</style><button onclick="document.title='Unexpected input'">Send</button>
<title>Fixture</title>`;
const server = createServer(async (req, res) => {
  if (
    ["/fixture", "/fixture?reset"].includes(req.url) &&
    req.method === "GET"
  ) {
    res.writeHead(200, { "Content-Type": "text/html" }).end(fixture);
    return;
  }
  if (
    req.headers.authorization !== "Bearer " + token ||
    req.method !== "POST"
  ) {
    res.writeHead(403).end();
    return;
  }
  try {
    let body = "";
    for await (const chunk of req) body += chunk;
    const data = JSON.parse(body);
    const result =
      req.url === "/api/computer/next"
        ? await sessions.next(token, data)
        : req.url === "/api/computer/apply"
          ? sessions.consume(token, data.id)
          : null;
    res
      .writeHead(result ? 200 : 404, { "Content-Type": "application/json" })
      .end(JSON.stringify(result));
  } catch {
    res.writeHead(400).end("{}");
  }
});
let context;
try {
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  await mkdir(extension);
  const src = new URL("../clients/chrome/", import.meta.url);
  for (const name of ["panel.html", "panel.js"])
    await copyFile(new URL(name, src), join(extension, name));
  // Only the disposable manifest grants loopback access so no toolbar or
  // permission dialog needs physical input. No external hosts are permitted.
  const manifest = JSON.parse(
    await readFile(new URL("manifest.json", src), "utf8"),
  );
  delete manifest.optional_host_permissions;
  manifest.host_permissions = ["http://127.0.0.1/*"];
  await writeFile(join(extension, "manifest.json"), JSON.stringify(manifest));
  const id = createHash("sha256")
    .update(extension)
    .digest("hex")
    .slice(0, 32)
    .replace(/./g, (c) => String.fromCharCode(97 + parseInt(c, 16)));
  const panelURL = "chrome-extension://" + id + "/panel.html";
  context = await chromium.launchPersistentContext(join(root, "profile"), {
    channel: "chromium",
    headless: true,
    executablePath: process.env.SAT_CHROME_PATH || undefined,
    viewport: { width: 960, height: 720 },
    args: [
      "--disable-extensions-except=" + extension,
      "--load-extension=" + extension,
      "--disable-background-networking",
      "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1",
    ],
  });
  context.setDefaultTimeout(9000);
  const external = [];
  await context.route("**/*", (route) => {
    const url = new URL(route.request().url());
    if (url.origin === origin || url.protocol === "chrome-extension:")
      return route.continue();
    external.push(url.origin);
    return route.abort();
  });
  const panel = await context.newPage();
  await panel.goto(panelURL);
  await panel.evaluate(
    (connection) => chrome.storage.session.set({ connection }),
    { origin, token },
  );
  await panel.reload();
  await panel.waitForFunction(() => !document.querySelector("#find").disabled);
  const page = await context.newPage();
  await page.goto(origin + "/fixture");
  await page.bringToFront();
  const search = () =>
    panel.evaluate(async () => {
      document.querySelector("#task").value = "Find the Send button";
      await document.querySelector("#find").onclick();
      return {
        review: document.querySelector("#review").textContent,
        status: document.querySelector("#status").textContent,
        paused: !document.querySelector("#apply").hidden,
      };
    });
  const result = await search();
  assert.equal(result.paused, true, result.status);
  assert.match(result.review, /Press button Send/);
  assert.deepEqual(
    plans.map((p) => p.scrollsLeft),
    [3, 2, 1],
  );
  assert.equal(await page.evaluate(() => scrollY), 1152);
  assert.equal(await page.title(), "Fixture");
  await panel.evaluate(() => document.querySelector("#stop").onclick());
  await page.evaluate(() =>
    document.body.insertAdjacentHTML("beforeend", '<input type="password">'),
  );
  assert.equal((await search()).paused, false);
  assert.equal(plans.length, 3);
  assert.equal(await page.title(), "Fixture");
  await page.goto(origin + "/fixture?reset");
  await page.evaluate(() => {
    addEventListener("scroll", () => history.replaceState({}, "", "#changed"), {
      once: true,
    });
  });
  const changed = await search();
  assert.equal(changed.paused, false);
  assert.match(changed.status, /Page changed/);
  assert.equal(plans.length, 4);
  assert.equal(await page.evaluate(() => scrollY), 576);
  assert.equal(await page.title(), "Fixture");
  assert.deepEqual(external, []);
  console.log(
    "Passed",
    context.browser().version(),
    "two scrolls to a reviewed press, discard, protected form stop and URL change stop. No input dispatched.",
  );
} finally {
  await context?.close();
  server.closeAllConnections();
  await new Promise((resolve) => server.close(resolve));
  await rm(root, { recursive: true, force: true });
}
