// No real provider keys. Do not send the temporary owner's password outside loopback.
import assert from "node:assert/strict";
import {randomUUID} from "node:crypto";
import {mkdtemp,rm,writeFile} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {once} from "node:events";
import {startWorkspace} from "../app/server.mjs";
const {chromium}=await import(process.env.SAT_PLAYWRIGHT_MODULE||"playwright");
const dir=await mkdtemp(join(tmpdir(),"sat-ui-")),password=randomUUID();
const config=join(dir,"connectors.json");
await writeFile(config,JSON.stringify({crm:{url:"https://example.invalid/private",bearer:randomUUID()},invalid:{url:"http://example.invalid"}}));
const server=startWorkspace({PORT:"0",SAT_OWNER_TOKEN:password,SAT_DATA_DIR:dir,OPENAI_API_KEY:"fixture",SAT_AGENT_ANTHROPIC_API_KEY:"secondary",SAT_CONNECTORS_FILE:config});
let browser;
try{
 await once(server,"listening");
 const origin="http://127.0.0.1:"+server.address().port;
 assert.equal((await fetch(origin+"/api/connector-names")).status,401);
 browser=await chromium.launch({executablePath:process.env.SAT_CHROME_PATH||undefined,headless:true});
 const page=await browser.newPage({httpCredentials:{username:"owner",password,origin},colorScheme:"dark"});
 const errors=[];
 page.setDefaultTimeout(8000);
 page.on("pageerror",e=>errors.push(e.message));
 page.on("console",m=>{if(m.type()==="error"&& !m.text().includes("404"))errors.push(m.text().slice(0,160))});
 const click=name=>page.getByRole("button",{name,exact:true}).click();
 await page.goto(origin);
 assert.deepEqual(await page.evaluate(async()=> (await fetch("/api/connector-names")).json()),{names:["crm"]});
 await page.locator("#prompt").waitFor();
 assert.equal(await page.locator("#setup").isVisible(), false);
 await page.goto(origin+"/agents");
 await page.locator("#name").fill("Reviewer");
 await page.locator("#slug").fill("reviewer");
 await page.locator("#body").fill("Review the brief");
 const model="extra/anthropic/claude-sonnet-5-5";
 await page.selectOption("#agent-model",model);
 await click("Save");
 await page.locator("#entries article").filter({hasText:"Additional API key"}).waitFor();
 await page.reload();
 await click("Edit");
 assert.equal(await page.inputValue("#agent-model"),model);
 await page.goto(origin+"/chat");
 await page.selectOption("#agent-picker",{index:1});
 assert.match(await page.locator("#agent-picker option:checked").innerText(),/anthropic/);
 assert.equal(await page.locator("#action-permission").isVisible(),false);
 await page.selectOption("#agent-picker",{index:0});
 await page.goto(origin);
 await click("Collapse sidebar");await click("Expand sidebar");await click("Switch theme");
 await page.goto(origin+"/tasks");
 await click("New task");
 await page.locator("#name").fill("Write brief");
 await page.locator("#body").fill("<img src=x>");
 await click("Save");
 const task=page.locator("#board article");
 await task.waitFor();
 assert.equal(await task.locator("img").count(),0);
 await page.getByLabel("Move Write brief").click();
 await page.getByRole("option",{name:"Blocked"}).click();
 await page.locator('section[aria-label="Blocked"] article').waitFor();
 await task.dragTo(page.locator('section[aria-label="In progress"]'));
 await page.locator('section[aria-label="In progress"] article').waitFor();
 await click("Edit");await page.locator("#name").fill("Edited brief");await click("Save");
 await page.getByRole("heading",{name:"Edited brief"}).waitFor();
 await click("Delete");await click("Cancel");
 await page.goto(origin+"/dashboard");
 await page.getByText("Happening now",{exact:true}).waitFor();
 await page.getByRole("link",{name:"Edited brief"}).first().waitFor();
 assert.equal(await page.getByText("Needs your attention",{exact:true}).count(),0);
 const recent=page.locator("details").filter({hasText:"Recent tasks"});
 await recent.locator("summary").click();
 await recent.locator("a svg").first().waitFor();
 await recent.getByText("In progress",{exact:true}).waitFor();
 await page.getByRole("button",{name:"Show In progress tasks"}).click();
 await page.getByRole("dialog").getByText("Edited brief").click();
 await page.waitForURL(origin+"/tasks");
 await page.locator("#editor").waitFor();
 assert.equal(await page.locator("#name").inputValue(),"Edited brief");
 assert.equal(await page.locator("html").getAttribute("data-theme"),"light");
 await page.goto(origin+"/settings");
 const factories=page.locator('#navigation a[href="/factories"]');
 await factories.waitFor();
 await page.getByLabel("Factories in sidebar").selectOption("hidden");
 await factories.waitFor({state:"detached"});
 await page.reload();
 await page.getByLabel("Factories in sidebar").waitFor();
 assert.equal(await factories.count(),0);
 await page.getByLabel("Factories in sidebar").selectOption("agents");
 await factories.waitFor();
 await page.getByLabel("Color preset").click();
 await page.locator('[role=option][aria-selected=false]').first().click();
 const theme=await page.locator("html").getAttribute("data-color-preset");
 assert.ok(theme);
 await page.reload();
 await page.locator("#appearance button").first().waitFor();
 assert.equal(await page.locator("html").getAttribute("data-color-preset"),theme);
 await click("Switch theme");
 for (const path of ["/factories","/workflows"]){
  await page.goto(origin+path);
  await page.locator("#name").fill("Plan");
  async function step(role){
   await page.getByLabel("Step name").fill(role);
   await page.getByLabel("Agent role",{exact:true}).fill(role);
   await page.getByLabel("Step instructions").fill("First | item\nAnother line");
  }
  await step("researcher");
  await click("Add step");await step("writer");
  await page.selectOption("#step-model",model);
  await click("Move earlier");await click("Save");
  await page.locator("#entries article").waitFor();
  assert.match(await page.locator("#entries li").first().innerText(),/writer/);
  await page.reload();await click("Edit");
  await page.locator(".sf-flow-node").filter({hasText:"writer"}).first().waitFor();
  assert.equal(await page.inputValue("#step-model"),model);
  assert.equal(await page.getByLabel("Step instructions").inputValue(),"First | item\nAnother line");
  await click("Move later");await click("Save");
  await page.locator("#entries li:first-child").filter({hasText:"researcher"}).waitFor();
 }
 const links=await page.locator("nav a").evaluateAll(list=>list.map(a=>a.pathname));
 assert.equal(links.length,16);
 for(const width of [1280,375]){
  await page.setViewportSize({width,height:860});
  for(const path of links){
   assert.equal((await page.goto(origin+path)).status(),200);
   await page.locator('nav a[aria-current="page"]').waitFor({state:"attached"});
   await page.locator("main h1:visible").first().waitFor();
   assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,path+" "+width);
   if(process.env.SAT_SCREENSHOTS && ["/dashboard","/tasks","/chat","/settings","/factories"].includes(path))
    await page.screenshot({path:join(process.env.SAT_SCREENSHOTS,path.slice(1)+width+".png")});
  }
 }
 await click("Open menu");await page.locator("nav a[href='/tasks']").click();
 await click("Delete");await click("Confirm");await task.waitFor({state:"detached"});
 assert.deepEqual(errors,[]);
 console.log("Passed 16 routes at both widths, themes, task lifecycle, connector redaction and mobile navigation.");
}finally{
 await browser?.close();await new Promise(resolve=>server.close(resolve));
 await rm(dir,{recursive:true,force:true});
}
