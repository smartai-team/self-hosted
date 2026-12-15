// Local owner and browser, simulated OpenAI issuer, JWKS, list and inference.
import assert from "node:assert/strict";
import {once} from "node:events";
import {randomBytes,randomUUID} from "node:crypto";
import {mkdtemp,rm} from "node:fs/promises";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {startWorkspace} from "../app/server.mjs";
import {fakeProvider} from "./mock-plan.mjs";
const {chromium}=await import(process.env.SAT_PLAYWRIGHT_MODULE || "playwright");
const dir=await mkdtemp(join(tmpdir(),"sat-plan-"));
const password=randomUUID();
const state={refresh:0,calls:0,sub:"test-owner"};
const original=globalThis.fetch;
globalThis.fetch=fakeProvider(state);
let server,browser;
try{
  server=startWorkspace({SAT_DATA_DIR:dir,PORT:"0",SAT_OWNER_TOKEN:password,SAT_CHATGPT_SECRET:randomBytes(32).toString("hex")});
  await once(server,"listening");
  const origin="http://127.0.0.1:"+server.address().port;
  state.redirect=origin+"/auth/callback";
  browser=await chromium.launch({executablePath:process.env.SAT_CHROME_PATH||undefined,headless:true});
  const page=await browser.newPage({httpCredentials:{origin,username:"owner",password}});
  page.setDefaultTimeout(8000);
  await page.route("**/*",async route=>{
    const url=new URL(route.request().url());
    if(url.origin===origin)return route.continue();
    if(url.origin!=="https://auth.openai.com"||url.pathname!=="/api/accounts/authorize")return route.abort();
    state.params=url.searchParams;
    const params=new URLSearchParams({client_id:"issued",state:state.params.get("state"),code:"fixture"});
    return route.fulfill({status:302,headers:{location:state.redirect+"?"+params}});
  });
  await page.goto(origin+"/chat");
  await page.locator("#connect-plan").click();
  await page.locator("#plan-ok").click();
  assert.equal(state.calls,0);
  assert.equal(await page.inputValue("#direct-model"),"chatgpt/eligible");
  await page.locator("#save").click();
  await page.locator("#prompt").fill("Say saved");
  await page.locator("#submit").click();
  await page.locator("#status").getByText("Complete",{exact:true}).waitFor();
  await page.reload();
  const data=await page.evaluate(async()=> (await fetch("/api/workspace")).json());
  assert.equal(data.runs[0].status,"complete");
  assert.equal(data.modelId,"chatgpt/eligible");
  assert.equal(state.calls,1);
  await page.goto(origin+"/settings");
  await page.locator("#disconnect-plan").click();
  await page.getByText("Disconnected.",{exact:true}).waitFor();
  assert.equal(await page.locator("#runtime-form").isVisible(),false);
  console.log("Plan browser sign-in, model selection, one simulated response, reload and disconnect passed");
}finally{
  globalThis.fetch=original;
  await browser?.close();
  if(server)await new Promise(resolve=>server.close(resolve));
  await rm(dir,{recursive:true,force:true});
}
