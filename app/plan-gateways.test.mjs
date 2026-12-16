import {test} from "node:test";
import assert from "node:assert/strict";
import {Readable} from "node:stream";
import {planGateways} from "./plan-gateways.mjs";

const keys={openclaw:"a".repeat(64),hermes:"b".repeat(64)};
const env={SAT_PLAN_CLAW:keys.openclaw,SAT_PLAN_HERMES:keys.hermes};
const reply={status:"completed",usage:{input_tokens:5,output_tokens:2},
  output:[{type:"message",content:[{type:"output_text",text:"ok"}]}]};
const ok={ok:true};
function fixture(run=async()=>reply) {
  const calls=[],tokens=[];
  const gateways=planGateways({models:()=>[{id:"chatgpt/a"},{id:"chatgpt/b"}],session:()=>"first",
    run(...args){calls.push(args);return run(...args)}},env,n=>tokens.push(n));
  const dispatch=(send,id="openclaw",model="a")=>gateways.dispatch(id,"chatgpt/"+model,{},new AbortController().signal,send);
  async function call(instructions,id="openclaw",key=keys[id],headers={},extra={}) {
    const body={model:"owner-plan",messages:[{role:"system",content:instructions},{role:"user",content:"hello"}],...extra};
    const req=Readable.from([Buffer.from(JSON.stringify(body))]);
    req.method="POST";
    req.headers={authorization:"Bearer "+key,...headers};
    const res={writeHead(status){this.status=status},end(text){this.text=text}};
    await gateways.handle(req,res,id);
    return res;
  }
  return {dispatch,call,calls,tokens};
}

test("only the live request on its own gateway can spend, once per distinct round",async()=>{
  const {dispatch,call,calls,tokens}=fixture();
  let expired;
  await dispatch(async({instructions})=>{
    expired=instructions;
    assert.equal((await call("")).status,403);
    assert.equal((await call(instructions,"hermes")).status,403);
    assert.equal((await call(instructions,"openclaw","")).status,403);
    assert.equal((await call(instructions,"openclaw",keys.hermes)).status,403);
    assert.equal((await call(instructions,"openclaw",undefined,{origin:"http://localhost"})).status,403);
    assert.equal((await call(instructions,"openclaw",undefined,{},{model:"other"})).status,400);
    assert.equal(calls.length,0);
    const response=await call(instructions);
    assert.equal(JSON.parse(response.text).choices[0].message.content,"ok");
    assert.equal((await call(instructions)).status,409);
    return ok;
  });
  assert.equal((await call(expired)).status,403);
  assert.equal(calls.length,1);
  assert.deepEqual(tokens,[7]);
  assert.equal(calls[0][2],"first");
  assert.equal(calls[0][1].aborted,true);
  assert.doesNotMatch(JSON.stringify(calls[0][0]),/sat-request/);
});

test("concurrent requests keep the approved model and reject ambiguous context",async()=>{
  const {dispatch,call,calls}=fixture();
  await dispatch(async a=>dispatch(async b=>{
    assert.equal((await call(a.instructions+b.instructions)).status,403);
    for(const body of [b,a])assert.equal((await call(body.instructions)).status,200);
    return ok;
  },"openclaw","b"));
  assert.deepEqual(calls.map(([request])=>request.model),["b","a"]);
});

test("gateway success requires a completed plan response and preserves plan error codes",async()=>{
  const {dispatch}=fixture();
  await assert.rejects(dispatch(async()=>ok),/RUNTIME_RESULT_UNCONFIRMED/);
  for(const [result,code] of [[{...reply,status:"incomplete"},/RUNTIME_RESULT_UNCONFIRMED/],[null,/CHATGPT_USAGE_LIMIT/]]) {
    const f=fixture(async()=>{if(!result)throw Error("CHATGPT_USAGE_LIMIT");return result});
    await assert.rejects(f.dispatch(async body=>{
      assert.equal((await f.call(body.instructions,"hermes")).status,400);
      return ok;
    },"hermes"),code);
  }
});

test("stream only complete tool arguments and omit unavailable counts",async()=>{
  const f=fixture(async()=>({status:"completed",output:[{type:"function_call",name:"sat_list_runs",arguments:"{}",call_id:"c1"}]}));
  await f.dispatch(async body=>{
    const {text}=await f.call(body.instructions,"hermes",undefined,{},{stream:true});
    assert.match(text,/sat_list_runs/);
    assert.match(text,/\[DONE\]/);
    assert.doesNotMatch(text,/usage/);
    return ok;
  },"hermes");
  assert.deepEqual(f.tokens,[]);
});
