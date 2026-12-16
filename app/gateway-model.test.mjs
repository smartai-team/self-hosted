import {test} from "node:test";
import assert from "node:assert/strict";
import {mkdtempSync,readFileSync,rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {initialize} from "../deploy/init-openclaw.mjs";
import catalog from "../packages/workspace/runtime/chat-models.json" with {type:"json"};

test("gateway boot uses allowlisted initial model and leaves custom policies untouched", t=>{
  const dir=mkdtempSync(join(tmpdir(),"sat-models-"));
  t.after(()=>rmSync(dir,{recursive:true,force:true}));
  const template=new URL("../deploy/openclaw.json",import.meta.url);
  const original=JSON.parse(readFileSync(template,"utf8"));
  assert.throws(()=>initialize(join(dir,"unknown"),template,"other/model",catalog));
  const file=join(dir,"plan");
  assert.equal(initialize(file,template,"sat/owner-plan",catalog),"new");
  const plan=JSON.parse(readFileSync(file,"utf8"));
  assert.deepEqual(plan.tools,{...original.tools,toolSearch:false});
  assert.equal(plan.models.providers.sat.apiKey,"${SAT_PLAN_KEY}");
  assert.equal(plan.models.providers.sat.baseUrl,"http://workspace:3780/internal/plan/openclaw/v1");
  assert.equal(initialize(file,template,"sat/owner-plan",catalog),"current");
  for(const [i,model] of catalog.entries()){
    const file=join(dir,String(i));
    assert.equal(initialize(file,template,model,catalog),"new");
    const config=JSON.parse(readFileSync(file,"utf8"));
    assert.equal(config.agents.defaults.model.primary,model);
    assert.deepEqual(config.tools,original.tools);
    assert.equal(initialize(file,template,model,catalog),"current");
    assert.equal(initialize(file,template,"openai/gpt-4.1-mini",catalog),"custom");
    const [provider,id]=model.split("/");
    if(["moonshot","zai"].includes(provider)){
      const info=config.models.providers[provider];
      assert.equal(info.models[0].id,id);
      assert.equal(info.apiKey,"${"+provider.toUpperCase()+"_API_KEY}");
    }
  }
});
