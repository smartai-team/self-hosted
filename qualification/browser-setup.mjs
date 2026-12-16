// Run after npm run build. The setup HTTP server and owner login are real.
// Only provider lookup and Docker launch are replaced in this loopback test.
import assert from "node:assert/strict";
import {once} from "node:events";
import {randomUUID} from "node:crypto";
import {mkdtemp, readFile, rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {createInterface} from "node:readline";
import {spawn} from "node:child_process";
import {parseEnv} from "node:util";
import {startWorkspace} from "../app/server.mjs";
const {chromium} = await import(process.env.SAT_PLAYWRIGHT_MODULE || "playwright");
const dir = await mkdtemp(join(tmpdir(), "sat-setup-"));
const password = randomUUID();
const child = spawn("python3", ["-I", "-c", `
import importlib.util,sys
from pathlib import Path
spec = importlib.util.spec_from_file_location("setup", "deploy/setup.py")
app = importlib.util.module_from_spec(spec)
spec.loader.exec_module(app)
app.check_key = lambda k, model: 'key' if k.endswith('bad') else None
attempts = iter([False, True])
app.launch = lambda project, endpoint, compose: next(attempts)
with app.Setup(Path(sys.argv[1]), "unix:///test") as server:
    server.claude = "/test/claude"
    print(server.origin + '/#' + server.token, flush=True)
    server.serve_forever()
`, dir], {stdio:["ignore","pipe","inherit"]});
let browser, server;
try {
  const [url] = await once(createInterface({input:child.stdout}), "line", {signal:AbortSignal.timeout(8000)});
  browser = await chromium.launch({executablePath:process.env.SAT_CHROME_PATH || undefined, headless:true});
  const page = await browser.newPage({colorScheme:"light",viewport:{width:390,height:844}});
  page.setDefaultTimeout(8000);
  const errors = [];
  page.on("pageerror", e => errors.push(e.name));
  await page.goto(url);
  await page.locator("#submit:enabled").waitFor();
  assert.equal(new URL(page.url()).hash, "");
  assert.equal(await page.locator("#retry").isVisible(), false);
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  const theme = async (target, color) => {
    await target.locator('html[data-theme="'+color+'"]').waitFor();
    assert.equal(await target.evaluate(() => getComputedStyle(document.documentElement).colorScheme), color);
  };
  const radio = name => page.getByRole("radio", {name,exact:true});
  await theme(page, "light");
  assert.ok(await radio("System").isChecked());
  await page.emulateMedia({colorScheme:"dark"});
  await theme(page, "dark");
  await radio("Light").check();
  await theme(page, "light");
  await page.goto(url);
  await page.locator("#submit:enabled").waitFor();
  await theme(page, "light");
  assert.ok(await radio("Light").isChecked());
  assert.equal(await page.locator("#provider option").count(),8);
  assert.ok(await page.locator("#password").evaluate(p=>p.getBoundingClientRect().top<document.querySelector("#provider").getBoundingClientRect().top));
  assert.equal(await page.getByText("Self-hosted workspace",{exact:true}).count(),0);
  await page.selectOption("#provider","chatgpt");
  assert.ok(await page.locator("#key").isHidden());
  await page.getByRole("button",{name:"Start workspace"}).waitFor();
  await page.selectOption("#provider","openai");
  await page.locator("#key").fill("AIza" + randomUUID());
  await page.selectOption("#provider","google");
  assert.equal(await page.inputValue("#key"), "");
  await page.selectOption("#model","google/gemini-4-neon");
  if (process.env.SAT_SETUP_SCREEN) await page.screenshot({path:process.env.SAT_SETUP_SCREEN, fullPage:true});
  await page.setViewportSize({width:1280,height:940});
  await page.locator("#password").fill(password);
  await radio("System").check();
  await theme(page,"dark");
  assert.ok(await page.inputValue("#password") === password);
  await page.locator("#password").fill("");
  if (process.env.SAT_SETUP_DESKTOP) await page.screenshot({path:process.env.SAT_SETUP_DESKTOP, fullPage:true});
  await radio("Dark").check();
  await page.emulateMedia({colorScheme:"light"});
  await theme(page, "dark");
  await page.locator("#password").fill(password);
  await page.locator("#key").fill("AIza" + randomUUID() + "bad");
  await page.locator("#key").press("Enter");
  await page.getByText(/wasn’t recognized/).waitFor();
  await assert.rejects(readFile(join(dir, ".env")), {code:"ENOENT"});
  await page.locator("#extra-keys summary").click();
  assert.equal(await page.locator('[data-provider="google"]').isVisible(),false);
  await page.locator('[data-provider="anthropic"]').fill("sk-ant-"+randomUUID());
  await page.locator("#key").fill("AIza" + randomUUID());
  await page.locator("#submit").click();
  await page.getByRole("button", {name:"Retry startup"}).click();
  const link = page.getByRole("link",{name:/Open Chat/});
  await link.waitFor();
  assert.equal(await link.getAttribute("href"), "http://127.0.0.1:3780/chat#sat-theme=dark");
  const text = await readFile(join(dir, ".env"), "utf8");
  assert.ok(!text.includes(password));
  assert.ok(text.includes("SAT_AGENT_ANTHROPIC_API_KEY="));
  server = startWorkspace({...parseEnv(text), PORT:"0", SAT_DATA_DIR:dir});
  await once(server,"listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  assert.equal((await fetch(origin+"/chat")).status,401);
  const owner = await browser.newPage({colorScheme:"light",httpCredentials:{username:"owner",password,origin}});
  owner.setDefaultTimeout(10000);
  await owner.goto(origin+"/chat"+new URL(await link.getAttribute("href")).hash);
  await owner.locator("#prompt").waitFor();
  const result = await owner.evaluate(async () => (await fetch("/api/workspace")).json());
  assert.equal(result.runtime, "lightweight");
  assert.equal(result.modelId,"google/gemini-4-neon");
  await theme(owner, "dark");
  assert.equal(new URL(owner.url()).hash, "");
  await owner.goto(origin+"/settings");
  const pref = owner.getByLabel("Theme",{exact:true});
  await pref.waitFor();
  assert.equal(await pref.inputValue(), "dark");
  await pref.selectOption("system");
  await theme(owner,"light");
  await owner.emulateMedia({colorScheme:"dark"});
  await theme(owner,"dark");
  await owner.reload();
  await pref.waitFor();
  assert.equal(await pref.inputValue(), "system");
  await owner.emulateMedia({colorScheme:"light"});
  await theme(owner,"light");
  assert.deepEqual(errors, []);
  await page.locator("#companion summary").click();
  await page.locator("#open-claude").click();
  await page.getByText("Continue in Terminal",{exact:true}).waitFor();
  assert.equal(await readFile(join(dir, ".env"), "utf8"), text);
  console.log("Setup, Claude Code handoff, key retry, owner authentication and Lightweight Chat passed");
} finally {
  child.kill();
  await browser?.close();
  if (server) await new Promise(resolve=>server.close(resolve));
  await rm(dir,{recursive:true,force:true});
}
