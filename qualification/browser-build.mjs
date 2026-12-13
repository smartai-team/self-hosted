// Use loopback storage and simulated provider transport only.
import { once } from "node:events";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import assert from "node:assert/strict";
import { startWorkspace } from "../app/server.mjs";
const { chromium } = await import(process.env.SAT_PLAYWRIGHT_MODULE || "playwright");
const root = await mkdtemp(join(tmpdir(), "sat-build-"));
const password = randomUUID();
const send = globalThis.fetch;
const source = `<html><head><!-- SAT_FORM {"title":"Request a quote","fields":[{"label":"Customer","type":"text","required":true},{"label":"Amount","type":"number","required":false}]} --><style>h1 { color: red } body{background:url(https://invalid.example/asset)}</style>
<meta http-equiv="refresh" content="0;url=https://invalid.example/refresh"></head>
<body><h1>First</h1><script>parent.document.title="changed"</script>
<a href="https://invalid.example/click" target="_blank">Go</a><img src="https://invalid.example/image"></body></html>`;
let browser, server;
const calls = [];
try {
  globalThis.fetch = async (url, init) => {
    assert.equal(new URL(url).hostname, "api.anthropic.com");
    calls.push(JSON.parse(init.body));
    const call = calls.at(-1);
    if (call.tools?.some(t => t.name === "sat_prepare_preview")) {
      const tool = (name,input) => Response.json({stop_reason:"tool_use",
        content:[{ type:"tool_use",id:"local"+calls.length,name,input }]});
      const html = {path:"index.html",revision:1}, style = {path:"site.css",revision:2};
      if (calls.length === 3) return tool("sat_apply_patch", {files:[
        {path:html.path, revision:0, edits:[{before:"", after:"<html><head></head><body><h1>Project</h1></body></html>"}]},
        {path:style.path, revision:0, edits:[{before:"", after:"h1 { color: blue }"}]},
      ]});
      if (calls.length === 4) return tool("sat_prepare_preview",{html,styles:[style]});
      return Response.json({stop_reason:"end_turn",content:[{type:"text",text:"Ready"}]});
    }
    return Response.json({stop_reason:"end_turn", content:[
      {type:"text", text:calls.length === 1 ? source : source.replace("First","Third")},
    ]});
  };
  server = startWorkspace({
    SAT_DATA_DIR: root, SAT_AGENT_WORKSPACE: root, PORT: "0",
    SAT_OWNER_TOKEN: password, ANTHROPIC_API_KEY: "fixture",
  });
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  browser = await chromium.launch({ executablePath: process.env.SAT_CHROME_PATH || undefined, headless: true });
  const page = await browser.newPage({ httpCredentials: { username: "owner", password, origin } });
  page.setDefaultTimeout(9000);
  const external = [];
  await page.context().route("**/*", route => {
    if (new URL(route.request().url()).origin === origin) return route.continue();
    external.push(route.request().url());
    return route.abort();
  });
  await page.goto(origin + "/build");
  await page.check('input[value="lightweight"]');
  await page.selectOption("#direct-model","anthropic/claude-sonnet-5-5");
  await page.click("#save");
  await page.fill("#prompt", "A new page");
  await page.click("#submit");
  const frame = page.frameLocator("iframe");
  await frame.getByRole("heading", {name:"First"}).waitFor();
  assert.equal(await page.locator("iframe").getAttribute("sandbox"), "");
  assert.equal(await frame.locator("a").getAttribute("href"), null);
  assert.equal(await frame.locator("h1").evaluate(el => getComputedStyle(el).color), "rgb(255, 0, 0)");
  const form = page.getByRole("region",{name:"Private form"});
  await form.getByLabel("Customer").fill("Sample <b>record</b>");
  await form.getByLabel("Amount").fill("42.50");
  await form.getByText("Add record").click();
  await form.getByText("Record saved.").waitFor();
  await form.getByText("Sample <b>record</b>").waitFor();
  assert.equal(await form.locator("b").count(),0);
  await page.getByText("Phone width").click();
  assert.equal((await page.locator("iframe").boundingBox()).width, 390);
  const original = new URL(page.url()).searchParams.get("run");
  await page.getByText("Page source", {exact:true}).click();
  const download = page.waitForEvent("download");
  await page.getByText("Download source", {exact:false}).click();
  assert.match((await download).suggestedFilename(), /\.html\.txt$/);
  await page.fill("#build-source",source.replace("First","Second"));
  await page.getByText("Save new version").click();
  await frame.getByRole("heading", {name:"Second"}).waitFor();
  assert.equal(calls.length, 1);
  await form.getByText("Edit",{exact:true}).click();
  await form.getByLabel("Customer").fill("Updated private row");
  await form.getByText("Save changes").click();
  await form.getByText("Updated private row").waitFor();
  await page.fill("#build-changes","Change title");
  await page.getByText("Revise with AI").click();
  await frame.getByRole("heading", {name:"Third"}).waitFor();
  assert.equal(calls.length, 2);
  assert.equal(calls[1].tools, undefined);
  assert.doesNotMatch(JSON.stringify(calls), /Updated private row|Sample <b>record/);
  assert.equal(JSON.parse(calls[1].messages[0].content).source, source.replace("First","Second"));
  await page.reload();
  await frame.getByRole("heading", {name:"Third"}).waitFor();
  await page.fill("#build-changes","Keep this draft");
  await page.getByLabel("Version history").selectOption(original);
  await frame.getByRole("heading", {name:"First"}).waitFor();
  assert.equal(await page.getByLabel("Version history").locator("option").count(), 3);
  await page.goBack();
  await frame.getByRole("heading", {name:"Third"}).waitFor();
  assert.equal(await page.inputValue("#build-changes"), "Keep this draft");
  await page.setViewportSize({width:375,height:720});
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth <= innerWidth));
  await form.getByText("Updated private row").waitFor();
  await form.getByText("Delete",{exact:true}).click();
  await page.getByRole("button",{name:"Confirm",exact:true}).click();
  await form.getByText("No records yet.").waitFor();
  await page.check("#allow-project");
  await page.fill("#prompt", "Build a project page");
  await page.click("#submit");
  await frame.getByRole("heading", {name:"Project"}).waitFor();
  assert.equal(await page.isChecked("#allow-project"), false);
  assert.equal(await frame.locator("h1").evaluate(el => getComputedStyle(el).color), "rgb(0, 0, 255)");
  await page.reload();
  await frame.getByRole("heading", {name:"Project"}).waitFor();
  await page.getByText("Add private form",{exact:true}).click();
  const draftSource = await page.inputValue("#build-source");
  assert.match(draftSource, /SAT_FORM/);
  assert.match(draftSource, /<h1>Project<\/h1>/);
  await page.getByText("Save new version",{exact:true}).click();
  await form.getByRole("heading",{name:"Waitlist"}).waitFor();
  await form.getByText("No records yet.").waitFor();
  assert.equal(calls.length,5);
  assert.deepEqual(external,[]);
  console.log("Passed Build preview isolation, source download, local edits, AI revision, version history, drafts, phone layout, private records and multi-file project preview.");
} finally {
  globalThis.fetch = send;
  await browser?.close();
  if (server) await new Promise(resolve => server.close(resolve));
  await rm(root,{recursive:true,force:true});
}
