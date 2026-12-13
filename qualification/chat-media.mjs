// Run against a freshly installed disposable workspace. Requests use its configured providers.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { setTimeout as delay } from "node:timers/promises";
const base = new URL(process.env.SAT_QUALIFICATION_URL);
assert.ok(
  base.protocol === "https:" ||
    (base.protocol === "http:" &&
      ["localhost", "127.0.0.1"].includes(base.hostname)),
);
assert.ok(process.env.SAT_OWNER_TOKEN);
const authorization =
  "Basic " +
  Buffer.from("owner:" + process.env.SAT_OWNER_TOKEN).toString("base64");
async function request(path, data) {
  const res = await fetch(new URL(path, base), {
    method: data ? "POST" : "GET",
    redirect: "error",
    headers: { authorization, "content-type": "application/json" },
    body: data && JSON.stringify(data),
    signal: AbortSignal.timeout(15000),
  });
  if (!res.ok) throw Error("HTTP_" + res.status);
  return res;
}
const api = async (path, body) => (await request(path, body)).json();
async function finish(id) {
  const deadline = Date.now() + 300000;
  do {
    const row = await api("/api/runs/" + id);
    if (row.status === "complete") return row;
    if (row.status !== "running") throw Error(row.error || "RUN_INCOMPLETE");
    await delay(700);
  } while (Date.now() < deadline);
  throw Error("QUALIFICATION_TIMEOUT");
}
import { createHash } from "node:crypto";
const { chromium } = await import(process.env.SAT_PLAYWRIGHT_MODULE || "playwright");
assert.ok(["localhost","127.0.0.1"].includes(base.hostname));
const runtimes = ["openclaw","hermes","lightweight"];
const only = process.argv[2];
if (only) assert.ok(runtimes.includes(only));
const natural = process.env.SAT_NATURAL_PROMPTS === "1";
const cases = ["factory","imagine","build"];
const focus = process.argv[3];
if (focus) assert.ok(cases.includes(focus));
assert.equal((await api("/api/workspace")).runs.length,0);
const browser = await chromium.launch({executablePath:process.env.SAT_CHROME_PATH || undefined,headless:true});
try {
  const page = await browser.newPage({httpCredentials:{username:"owner",password:process.env.SAT_OWNER_TOKEN,origin:base.origin}});
  await page.route("**/*",route=>new URL(route.request().url()).origin===base.origin?route.continue():route.abort());
  for(const runtime of runtimes.filter(r=>!only || r===only)){
    await page.goto(base.origin+"/settings");
    await page.locator('input[value="'+runtime+'"]').check();
    await page.locator("#save").click();
    await page.locator("#prompt").waitFor();
    assert.equal((await api("/api/workspace")).runtime,runtime);
    async function chat(prompt,write,trace){
      await page.locator("#feature").selectOption("chat");
      await page.locator("#allow-actions").setChecked(write);
      await page.locator("#prompt").fill(prompt);
      const sent=page.waitForResponse(r=>r.url()===base.origin+"/api/runs" && r.request().method()==="POST");
      await page.locator("#submit").click();
      const response=await sent;
      assert.equal(response.status(),202);
      const {id}=await response.json();
      trace.push(id);
      const run=await finish(id);
      assert.equal(run.runtime,runtime);
      await page.locator("#detail pre").first().waitFor();
      return run;
    }
    for(const feature of cases.filter(f=>!focus || f===focus)){
      const receipt={runtime,feature,chat:[],natural};
      try {
        const marker=randomUUID().slice(0,8);
        const saved=feature==="factory" ? await api("/api/operations/save",{id:randomUUID(),revision:0,value:{
          kind:"factory",name:"Editorial "+runtime,steps:[
            {agent:"writer",name:"Draft",instructions:"Include the exact reference "+marker+" in your output."},
            {agent:"editor",name:"Review",instructions:"Check the draft and preserve the exact reference "+marker+" in your result."}
          ]}}):null;
        const before=new Set((await api("/api/workspace")).runs.map(r=>r.id));
        const ownerBrief = saved
          ? "Run the saved Factory named " + saved.name + " to write one original sentence about the sea. Include the reference from its saved step instructions. Give me the run ID."
          : feature === "imagine"
            ? "Generate one image in Imagine. Make a blue lighthouse icon on white with no lettering."
            : "Build a static web page with the heading Harbor " + marker + ".";
        const run=await chat(natural ? ownerBrief : saved
          ? "Run the saved Factory named "+saved.name+" now using sat_run_operation with ID "+saved.id+" and this brief: Write one original sentence about the sea. Include the reference from the saved step instructions. The deliverable is plain text only, no external sources or tools are needed. Return the new run ID."
          : "Start one SAT "+feature+" run now using sat_start_run. The brief is: "+(feature==="imagine"?"A simple blue lighthouse icon on white, no letters.":"Build a static HTML page with heading Harbor "+marker)+". Return the run ID.",true,receipt.chat);
        const created=(await api("/api/workspace")).runs.filter(r=>!before.has(r.id)&&r.feature===feature);
        if(created.length!==1) throw Error("CHILD_COUNT_INVALID");
        receipt.child=created[0].id;
        const child=await finish(receipt.child);
        assert.equal(child.runtime,runtime);
        assert.ok(run.tools.some(t=>t.tool===(saved?"sat_run_operation":"sat_start_run")&&t.status==="complete"));
        if(saved){
          assert.equal(child.operation?.id,saved.id);
          assert.ok(child.result.includes(marker));
          const check=await chat(natural ? "What were the two step names and the exact reference in the saved Factory results for run " + child.id + "?" : "Read the recorded Factory step receipts of run "+child.id+" with sat_factory_receipts. Tell me both step names and the exact reference in their outputs.",false,receipt.chat);
          if(!check.tools.some(t=>t.tool==="sat_factory_receipts"&&t.status==="complete")||!check.result.includes(marker)||!/draft/i.test(check.result)||!/review/i.test(check.result))throw Error("RECEIPT_NOT_VERIFIED");
        }else if(feature==="imagine"){
          const png=Buffer.from(await (await request("/api/runs/"+child.id+"/image")).arrayBuffer());
          assert.ok(png.length>200 && png.subarray(0,8).equals(Buffer.from("89504e470d0a1a0a","hex")));
          receipt.sha256=createHash("sha256").update(png).digest("hex");
          await page.goto(base.origin+"/?run="+child.id);
          await page.locator("#detail img").waitFor();
          await page.locator("#detail img").evaluate(async img=>{await img.decode();if(!img.naturalWidth)throw Error("EMPTY_IMAGE")});
        }else assert.ok((await (await request("/api/runs/"+child.id+"/preview")).text()).includes(marker));
        receipt.status="passed";
      }catch(e){receipt.status="failed";receipt.error=/^[A-Z_0-9]+$/.test(e.message)?e.message:"EVIDENCE_MISSING";process.exitCode=1;}
      console.log(JSON.stringify(receipt));
    }
  }
}finally{await browser.close()}
