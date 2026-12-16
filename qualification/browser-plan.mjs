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
const remote=fakeProvider(state);
const localKeys={openclaw:randomBytes(32).toString("hex"),hermes:randomBytes(32).toString("hex")};
const env={
  OPENCLAW_BASE_URL:"http://openclaw:18789",OPENCLAW_GATEWAY_TOKEN:randomUUID(),
  HERMES_BASE_URL:"http://hermes:8642",HERMES_API_KEY:randomUUID(),
  SAT_PLAN_CLAW:localKeys.openclaw,SAT_PLAN_HERMES:localKeys.hermes,
};
let origin;
globalThis.fetch=async (url,options)=>{
  const runtime=new URL(url).hostname;
  if(!Object.hasOwn(localKeys,runtime))return remote(url,options);
  // Simulate each gateway's model client. Use the real local HTTP endpoint.
  const turn=JSON.parse(options.body);
  const result=await original(origin+"/internal/plan/"+runtime+"/v1/chat/completions",{
    method:"POST",headers:{Authorization:"Bearer "+localKeys[runtime],"Content-Type":"application/json"},
    body:JSON.stringify({model:"owner-plan",messages:[
      {role:"system",content:turn.instructions},{role:"user",content:"Say saved"}]})
  });
  assert.equal(result.status,200);
  const text=(await result.json()).choices[0].message.content;
  return Response.json({status:"completed",output:[{type:"message",role:"assistant",content:[{type:"output_text",text}]}]});
};
let server,browser;
try{
  server=startWorkspace({...env,SAT_DATA_DIR:dir,PORT:"0",SAT_OWNER_TOKEN:password,SAT_CHATGPT_SECRET:randomBytes(32).toString("hex")});
  await once(server,"listening");
  origin="http://127.0.0.1:"+server.address().port;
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
  for (const runtime of ["lightweight","openclaw","hermes"]) {
  await page.locator('input[name="runtime"][value="'+runtime+'"]').check();
  assert.ok(await page.locator("#direct-model").isVisible());
  await page.locator("#save").click();
  await page.locator("#prompt").fill("Say saved");
  await page.locator("#submit").click();
  await page.locator("#status").getByText("Complete",{exact:true}).waitFor();
  await page.reload();
  const data=await page.evaluate(async()=> (await fetch("/api/workspace")).json());
  assert.equal(data.runs[0].status,"complete");
  assert.equal(data.modelId,"chatgpt/eligible");
  assert.equal(data.runtime,runtime);
  assert.equal(data.runs[0].runtime,runtime);
  await page.goto(origin+"/settings");
  }
  assert.equal(state.calls,3);
  await page.locator("#disconnect-plan").click();
  await page.getByText("Disconnected.",{exact:true}).waitFor();
  assert.equal(await page.locator("#runtime-form").isVisible(),false);
  console.log("Plan browser sign-in, model selection, three simulated runtime responses, reload and disconnect passed");
}finally{
  globalThis.fetch=original;
  await browser?.close();
  if(server)await new Promise(resolve=>server.close(resolve));
  await rm(dir,{recursive:true,force:true});
}
