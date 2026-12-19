import assert from "node:assert/strict";
import { test } from "node:test";
import { chatOptions, streamReply } from "./client.mjs";
import { createPanel } from "./server.mjs";
import { PassThrough } from "node:stream";
import { EventEmitter } from "node:events";

async function setup(t, props={}, options) {
  const server = createPanel({status: async () => true, confirm: async () => true, ...props},options);
  t.after(server.close);
  const {origin, hash} = new URL(await server.listen());
  let secret = hash.slice(1);
  const send = (name, extra={}, body="") => fetch(origin + "/" + name, {
    method:"POST", body,
    headers: { "content-type":"application/octet-stream","sec-fetch-site":"same-origin",
      origin, "x-session":secret, ...extra },
  });
  const pair = async () => {
    assert.match(await (await send("pair")).text(), /^\d{6}$/);
    const result = await (await send("confirm")).json();
    secret = result.session;
    return result;
  };
  return {send, pair, initial:secret, origin};
}

test("only one local tab can pair, foreign and stale requests cannot control it", async t => {
  const {send, pair, initial, origin} = await setup(t);
  assert.equal((await send("pair",{origin:"https://example.invalid"})).status,403);
  assert.equal((await send("status")).status,403);
  const grant = await pair();
  assert.notEqual(grant.session, initial);
  assert.equal((await send("pair")).status,403);
  assert.equal((await send("status",{"x-session":initial})).status,403);
  assert.equal((await send("status",{"sec-fetch-site":"cross-site"})).status,403);
  assert.equal((await send("status")).status,200);
  const page = await fetch(origin);
  assert.match(page.headers.get("content-security-policy"), /frame-ancestors 'none'/);
  assert.equal((await fetch(origin+"/start.mjs")).status,403);
});
test("a signed-out operator can use native sign-in without enabling API chat", async t => {
  const child = Object.assign(new EventEmitter(), {stdio:[null,null,null,new PassThrough()],
    stdin:new PassThrough(), stdout:new PassThrough(), kill(){ this.emit("exit"); }});
  const {send,pair}=await setup(t,{status:async()=>false,terminal:()=>child});
  await pair();
  assert.equal((await send("terminal")).status,204);
  assert.equal((await send("ask",{},"hello")).status,403);
});
test("native credentials are selected only by the operator and remain scoped to the chosen provider", async () => {
  const {localOptions} = await import("./client.mjs");
  const fixture = {ANTHROPIC_API_KEY:"sk-ant-api03-fixture", AWS_PROFILE:"fixture",
    CLOUD_ML_REGION:"test", ANTHROPIC_FOUNDRY_RESOURCE:"test", UNKNOWN:"private"};
  assert.deepEqual(localOptions("/",fixture,"console").env, {ANTHROPIC_API_KEY:fixture.ANTHROPIC_API_KEY});
  for (const [provider,key] of [["bedrock","AWS_PROFILE"],["vertex","CLOUD_ML_REGION"],["foundry","ANTHROPIC_FOUNDRY_RESOURCE"]]) {
    assert.deepEqual(localOptions("/",fixture,provider).env,
      {["CLAUDE_CODE_USE_"+provider.toUpperCase()]:"1", [key]:fixture[key]});
  }
  assert.throws(() => localOptions("/",{ANTHROPIC_API_KEY:"sk-ant-oat-fixture"},"console"));
  assert.throws(() => localOptions("/",fixture,"other"));
});
test("one local terminal, ordered input and explicit stop", async t => {
  const child = Object.assign(new EventEmitter(), {stdio:[null,null,null,new PassThrough()],
    stdin:new PassThrough(), stdout:new PassThrough(), kill(){ this.killed=true; this.emit("exit"); }});
  const {send,pair}=await setup(t,{terminal:()=>child});
  await pair();
  assert.equal((await send("terminal")).status,204);
  assert.equal((await send("terminal")).status,403);
  child.stdout.write("local");
  const size={"x-rows":"24","x-cols":"80","x-sequence":"0"};
  assert.equal(await (await send("screen",size,"test")).text(),"local");
  assert.equal((await send("screen",size,"test")).status,409);
  assert.equal(child.stdin.read().toString(),"test");
  await send("end");
  assert.equal(child.killed,true);
});
test("the SDK uses the local client, explicit API key and an isolated directory", () => {
  for (const invalid of [undefined, "", "sk-ant-oat01-example", "sk-ant-ort01-example"]) {
    assert.throws(()=>chatOptions("cli","dir",invalid), /API key/);
  }
  const opts=chatOptions("cli","dir","sk-ant-api03-fixture");
  assert.equal(opts.pathToClaudeCodeExecutable,"cli");
  assert.equal(opts.env.CLAUDE_CONFIG_DIR,"dir");
  assert.deepEqual(opts.tools,[]);
  assert.equal(opts.persistSession,false);
  assert.equal(opts.env.CLAUDE_CODE_OAUTH_TOKEN,undefined);
  assert.equal(opts.env.ANTHROPIC_BASE_URL,undefined);
});
test("report only completed results, never retry incomplete or failed requests",async()=>{
  const delta={type:"stream_event",event:{type:"content_block_delta",delta:{type:"text_delta",text:"hi"}}};
  for(const result of [null,{type:"result",subtype:"error"},{type:"result",subtype:"success",result:"ok"}]){
    const rows=[];
    let count=0;
    async function* fake(){count++;yield delta;if(result)yield result;}
    const reply=streamReply(fake,{},"question",row=>rows.push(row));
    if(result?.result)await reply;else await assert.rejects(reply);
    assert.equal(count,1);
    assert.equal(rows[0].delta,"hi");
    assert.equal(rows.at(-1).result,result?.result);
  }
});
test("concurrent API submissions are refused and incomplete streams are visible",async t=>{
  const pending=Promise.withResolvers();
  const started=Promise.withResolvers();
  const {send,pair}=await setup(t,{api:true,async ask(){
    started.resolve();await pending.promise;throw Error("private");
  }});
  await pair();
  const first=send("ask",{},"first");
  await started.promise;
  assert.equal((await send("ask",{},"second")).status,409);
  pending.resolve();
  assert.equal(await (await first).text(),'{"error":true}\n');
});

test("operator refusal never grants control",async t=>{
  const {send}=await setup(t,{confirm:async()=>false});
  assert.equal((await send("pair")).status,200);
  assert.equal((await send("confirm")).status,403);
});
test("disconnect stops the terminal without an end request", async t=>{
  const child = Object.assign(new EventEmitter(), {stdio:[null,null,null,new PassThrough()],
    stdin:new PassThrough(),stdout:new PassThrough(),kill(){this.killed=true;this.emit("exit");}});
  const {send,pair}=await setup(t,{terminal:()=>child},{disconnectMs:40});
  await pair();
  assert.equal((await send("terminal")).status,204);
  await new Promise(resolve=>setTimeout(resolve,180));
  assert.equal(child.killed,true);
});
test("no checkout or implicit developer secrets reach the interactive child",async()=>{
  const {localOptions}=await import("./client.mjs");
  assert.deepEqual(localOptions("/work",{HOME:"/user",ANTHROPIC_API_KEY:"fixture",OTHER_KEY:"fixture"}),
    {cwd:"/work",env:{HOME:"/user"}});
});

for (const cleanup of ["completed", "stalled", "failed"]) {
  test("end waits for SDK cleanup: " + cleanup, async t => {
    const started = Promise.withResolvers(), cancelled = Promise.withResolvers(), release = Promise.withResolvers();
    const {send, pair} = await setup(t, {api:true, async ask(_, control) {
      control.signal.addEventListener("abort", cancelled.resolve, {once:true});
      started.resolve();
      await release.promise;
      if (cleanup === "failed") throw Error("cleanup failed");
    }}, {shutdownMs:cleanup === "stalled" ? 50 : 3000});
    await pair();
    const pending = send("ask", {}, "test message");
    await started.promise;
    let acknowledged = false;
    const end = send("end").then(res => { acknowledged = true; return res.status; });
    await cancelled.promise;
    await new Promise(resolve => setTimeout(resolve, 10));
    assert.equal(acknowledged, false);
    if (cleanup !== "stalled") release.resolve();
    try { assert.equal(await end, cleanup === "completed" ? 204 : 503); }
    finally { release.resolve(); await (await pending).text(); }
  });
}
