import assert from "node:assert/strict";
import {test} from "node:test";
import {once} from "node:events";
import {randomUUID} from "node:crypto";
import {mkdtemp,rm} from "node:fs/promises";
import {join} from "node:path";
import {tmpdir} from "node:os";
import {startWorkspace} from "./server.mjs";

test("explicit role and step models are pinned, checked before spend and billed only on the selected route",async t=>{
  const dir=await mkdtemp(join(tmpdir(),"sat-assign-")),password=randomUUID(),send=globalThis.fetch;
  let server;
  t.after(async()=>{
    globalThis.fetch=send;
    if(server?.listening)await new Promise(r=>server.close(r));
    await rm(dir,{recursive:true,force:true});
  });
  const env={SAT_DATA_DIR:dir,SAT_OWNER_TOKEN:password,PORT:"0",OPENAI_API_KEY:"primary",
    SAT_AGENT_ANTHROPIC_API_KEY:"only-claude",SAT_AGENT_GEMINI_API_KEY:"only-google"};
  const seen=[];
  globalThis.fetch=async(url,options)=>{
    const host=new URL(url).hostname,body=JSON.parse(options.body),h=new Headers(options.headers);
    const factory=JSON.stringify(body).includes("Factory step");
    const text=factory?JSON.stringify({outcome:"complete",output:"fixture",handoff:"ready",approved:true}):"answer "+host;
    seen.push(host);
    if(host==="api.anthropic.com"){
      assert.equal(h.get("x-api-key"),"only-claude");
      return Response.json({stop_reason:"end_turn",content:[{type:"text",text}]});
    }
    if(host==="generativelanguage.googleapis.com"){
      assert.equal(h.get("authorization"),"Bearer only-google");
      return Response.json({choices:[{finish_reason:"stop",message:{role:"assistant",content:text}}]});
    }
    assert.equal(host,"api.openai.com");
    assert.equal(h.get("authorization"),"Bearer primary");
    return Response.json({status:"completed",output:[{type:"message",role:"assistant",content:[{type:"output_text",text}]}]});
  };
  async function api(path,body,expected=200){
    const r=await send("http://127.0.0.1:"+server.address().port+"/api/"+path,{method:body?"POST":"GET",
      headers:{authorization:"Basic "+Buffer.from("owner:"+password).toString("base64"),"content-type":"application/json"},
      body:body&&JSON.stringify(body)});
    const result=await r.json();
    assert.equal(r.status,expected,JSON.stringify(result));
    return result;
  }
  server=startWorkspace(env);await once(server,"listening");
  const models=(await api("operations")).agentModels;
  assert.ok(!JSON.stringify(models).includes("only-"));
  const a=models.find(m=>m.id.startsWith("extra/anthropic/")).id,b=models.find(m=>m.id.startsWith("extra/google/")).id;
  const assign=(value,status=200)=>api("operations/save",{value,revision:0,id:randomUUID()},status);
  const run=async def=>{
    const id=randomUUID(),request={id,operation:def.id,brief:"do the work",revision:1};
    await api("operations/run",request,202);
    for(let n=0;n<100;n++){
      const record=await api("runs/"+id);
      if(record.status!=="running"){
        assert.equal(record.status,"complete",record.error);
        await api("operations/run",request);
        return record;
      }
      await new Promise(r=>setTimeout(r,10));
    }
    assert.fail("run did not settle");
  };
  const analyst={kind:"delegation",name:"Analyst",agent:"analyst",instructions:"Check",agentModel:a};
  await assign({...analyst,agentModel:"openrouter/unknown"},409);
  const role=await assign(analyst);
  await api("operations/run",{id:randomUUID(),brief:"stale",operation:role.id,revision:2},409);
  assert.equal((await run(role)).result,"answer api.anthropic.com");
  assert.deepEqual(seen.splice(0),["api.anthropic.com"]);
  const state=await api("workspace");
  const child=await api("runs/"+state.runs.find(r=>r.feature==="agent").id);
  assert.equal(child.modelId,a);
  assert.equal(child.runtime,"lightweight");
  const steps=[{agent:"research",name:"Research",instructions:"Gather",agentModel:b},
    {agent:"review",name:"Review",instructions:"Verify",agentModel:a}];
  const workflow=await assign({kind:"workflow",name:"Brief",steps});
  await run(workflow);
  assert.deepEqual(seen.splice(0),["generativelanguage.googleapis.com","api.anthropic.com"]);
  await run(await assign({kind:"factory",name:"Brief",steps}));
  assert.deepEqual(seen.filter(h=>h!=="api.openai.com"),["generativelanguage.googleapis.com","api.anthropic.com"]);
  seen.length=0;
  const schedule={id:randomUUID(),operation:role.id,brief:"brief",minutes:60};
  await api("operations/schedule",schedule,409);
  await api("operations/schedule",{...schedule,revision:2},409);
  assert.equal((await api("operations")).schedules.length,0);
  await api("operations/schedule",{...schedule,revision:1});
  await api("operations/schedule",{...schedule,revision:1});
  assert.equal((await api("operations")).schedules.length,1);
  await api("operations/save",{id:role.id,revision:1,value:{...analyst,agentModel:b}},409);
  await new Promise(resolve=>server.close(resolve));
  delete env.SAT_AGENT_ANTHROPIC_API_KEY;
  env.ANTHROPIC_API_KEY="different-account";
  server=startWorkspace(env);await once(server,"listening");
  await api("operations/run",{id:randomUUID(),operation:workflow.id,revision:1,brief:"check"},409);
  await api("operations/schedule",{...schedule,id:randomUUID(),operation:workflow.id,revision:1},409);
  assert.equal((await api("operations")).schedules.length,1);
  assert.deepEqual(seen,[]);
});
