import assert from "node:assert/strict";
import {test} from "node:test";
import {DatabaseSync} from "node:sqlite";
import {randomBytes} from "node:crypto";
import {chatGPT} from "./chatgpt.mjs";
import {createRuntimeRouter} from "../dist/runtime/engines.js";

import {fakeProvider} from "../qualification/mock-plan.mjs";
function fixture(t) {
  const db=new DatabaseSync(":memory:");
  t.after(()=>db.close());
  const secret=randomBytes(32).toString("hex");
  const state={db,secret,refresh:0,calls:0,sub:"owner"};
  const send=fakeProvider(state);
  state.create=()=>chatGPT(db,secret,send);
  state.plan=state.create();
  state.start=async()=>{
    const {url,cookie}=await state.plan.begin();
    state.params=new URL(url).searchParams;
    const params=new URLSearchParams({client_id:"issued",state:state.params.get("state"),code:"fixture"});
    return {params,cookie,finish:()=>state.plan.finish(params,cookie)};
  };
  return state;
}
test("plan consent binds the browser, PKCE, nonce, signed account and scopes",async t=>{
  const s=fixture(t);
  const first=await s.start();
  await assert.rejects(s.plan.finish(first.params,"wrong"));
  const invalid=new URLSearchParams(first.params);
  invalid.set("state","bad");
  await assert.rejects(s.plan.finish(invalid,first.cookie));
  for (const key of ["badNonce","invalid","denied"]) {
    s[key]=true;
    await assert.rejects((await s.start()).finish());
    s[key]=false;
    assert.deepEqual(s.plan.models(),[]);
  }
  assert.equal(await (await s.start()).finish(),true);
  const host=s.params.get("ext_agent_host_id");
  const again=await s.start();
  assert.equal(s.params.get("client_id"),"issued");
  assert.equal(s.params.get("ext_agent_host_id"),host);
  s.sub="other";
  await assert.rejects(again.finish());
  await assert.rejects(again.finish());
  assert.equal(s.calls,0);
});
test("plan survives restart, rotates once, requires completed stream and disconnects without API fallback",async t=>{
  const s=fixture(t);
  await (await s.start()).finish();
  const bytes=s.db.prepare("SELECT sealed FROM plan_connection").get().sealed;
  assert.equal(Buffer.from(bytes).includes("temporary-access"),false);
  const plan=s.create();
  assert.equal(plan.models().length,1);
  const router=createRuntimeRouter({OPENAI_API_KEY:"ignored"},()=>assert.fail(),undefined,plan);
  const run=()=>router.run("lightweight",{modelId:"chatgpt/eligible",prompt:"hello",session:"qa",agent:"main"});
  assert.deepEqual(await Promise.all([run(),run()]),["saved","saved"]);
  assert.equal(s.refresh,1);
  s.cut=true;
  await assert.rejects(run(),/UNCONFIRMED/);
  s.limit=true;
  await assert.rejects(run(),/USAGE_LIMIT/);
  assert.equal(await plan.disconnect(),true);
  await assert.rejects(run(),/RUNTIME_NOT_CONFIGURED/);
  assert.equal(s.calls,4);
  assert.deepEqual(s.create().models(),[]);
});
test("failed remote revocation clears the local plan and reports uncertainty",async t=>{
  const s=fixture(t);
  await (await s.start()).finish();
  s.offline=true;
  assert.equal(await s.plan.disconnect(),false);
  assert.deepEqual(s.create().models(),[]);
});
for(const [scenario,change,accepted] of [
  ["wrong signature",{invalid:true},false],
  ["wrong subject",{sub:"other"},false],
  ["wrong nonce",{badNonce:true},false],
  ["omitted nonce",{omitNonce:true},true],
  ["omitted ID token",{omitID:true},true],
])test("rotated plan identity: "+scenario,async t=>{
  const s=fixture(t);
  await (await s.start()).finish();
  const snapshot=()=>s.db.prepare("SELECT sealed FROM plan_connection").get().sealed;
  const before=snapshot();
  Object.assign(s,change);
  const run=s.plan.run({model:"eligible",input:"hi"},AbortSignal.timeout(5000));
  if (accepted) {
    assert.equal((await run).status,"completed");
    assert.equal(s.calls,1);
  } else {
    await assert.rejects(run,/CHATGPT_RECONNECT_REQUIRED/);
    assert.deepEqual(snapshot(),before);
    assert.equal(s.calls,0);
  }
});
test("an expired code retries the issued client with fresh PKCE, never a connected session",async t=>{
  const s=fixture(t);
  s.expired=true;
  const first=await s.start(), challenge=s.params.get("code_challenge");
  await assert.rejects(first.finish(),/GRANT_EXPIRED/);
  s.plan=s.create();
  assert.deepEqual(s.plan.models(),[]);
  s.expired=false;
  const second=await s.start();
  assert.equal(s.params.get("client_id"),"issued");
  assert.notEqual(s.params.get("code_challenge"),challenge);
  assert.equal(await second.finish(),true);
});
test("streamed limits pause further requests until reconnect, temporary outages do not",async t=>{
  const s=fixture(t);
  await (await s.start()).finish();
  const run=()=>s.plan.run({model:"eligible",input:"hi"},AbortSignal.timeout(5000));
  s.streamError="subscription_sharing_usage_unavailable";
  await assert.rejects(run(),/USAGE_UNAVAILABLE/);
  s.streamError="subscription_sharing_usage_limit_exceeded";
  await assert.rejects(run(),/USAGE_LIMIT/);
  s.plan=s.create();
  s.streamError=null;
  await assert.rejects(run(),/USAGE_LIMIT/);
  assert.equal(s.calls,2);
  await (await s.start()).finish();
  assert.equal((await run()).status,"completed");
});
test("a run queued behind reconnect pauses the session whose credit it uses",async t=>{
  const s=fixture(t);
  await (await s.start()).finish();
  const reconnect=await s.start();
  s.streamError="subscription_sharing_usage_limit_exceeded";
  const run=()=>s.plan.run({model:"eligible",input:"hi"},AbortSignal.timeout(5000));
  await Promise.all([reconnect.finish(),assert.rejects(run(),/USAGE_LIMIT/)]);
  s.plan=s.create();
  s.streamError=null;
  await assert.rejects(run(),/USAGE_LIMIT/);
  assert.equal(s.calls,1);
});

test("accept the sole registered audience in either OIDC shape, reject other recipients",async t=>{
  const s=fixture(t);
  for(const aud of [[],["other"],["issued","other"],"other"]){
    s.aud=aud;
    await assert.rejects((await s.start()).finish());
  }
  s.aud=["issued"];
  s.azp="other";
  await assert.rejects((await s.start()).finish());
  assert.deepEqual(s.plan.models(),[]);
  s.azp="issued";
  assert.equal(await (await s.start()).finish(),true);
});

test("ChatGPT accepts only the configured loopback port behind a Docker mapping", async t => {
  const {startWorkspace} = await import("./server.mjs");
  const {once} = await import("node:events");
  const {request} = await import("node:http");
  const {mkdtemp, rm} = await import("node:fs/promises");
  const {tmpdir} = await import("node:os");
  const {join} = await import("node:path");
  const dir = await mkdtemp(join(tmpdir(), "sat-mapping-"));
  t.after(() => rm(dir, {recursive:true, force:true}));
  const password = randomBytes(32).toString("hex");
  const env = {PORT:"0", SAT_DATA_DIR:dir, SAT_OWNER_TOKEN:password, SAT_CHATGPT_SECRET:randomBytes(32).toString("hex")};
  for (const port of ["0", "3780/path", "65536", "3780@other"]) {
    assert.throws(() => startWorkspace({...env, SAT_LOCAL_PORT:port}), /Invalid local/);
  }
  for (const port of [80, 443]) {
    const plan = fixture(t).plan;
    const {url} = await plan.begin(port);
    assert.equal(new URL(url).searchParams.get("redirect_uri"), new URL("http://127.0.0.1:"+port+"/auth/callback").href);
  }
  const server = startWorkspace({...env, SAT_LOCAL_PORT:"43651"});
  t.after(() => new Promise(resolve => server.close(resolve)));
  await once(server, "listening");
  function begin(host, origin) {
    return new Promise((resolve,reject) => {
      const req = request({hostname:"127.0.0.1", port:server.address().port, method:"POST",
        path:"/api/plan/begin", headers:{host,origin,"Content-Type":"application/json",
          authorization:"Basic "+Buffer.from("owner:"+password).toString("base64")}},
        res => {
          let body = "";
          res.on("data", chunk => body += chunk);
          res.on("end", () => resolve({status:res.statusCode, body}));
        });
      req.on("error",reject);
      req.end("{}");
    });
  }
  const host = "127.0.0.1:43651";
  assert.equal((await begin("127.0.0.1:3780", "http://127.0.0.1:3780")).status, 403);
  assert.equal((await begin(host, "http://127.0.0.1:3780")).status, 403);
  const result = await begin(host, "http://"+host);
  assert.equal(result.status, 200);
  assert.equal(new URL(JSON.parse(result.body).url).searchParams.get("redirect_uri"), "http://"+host+"/auth/callback");
});
