// Local model endpoint for the two bundled gateway clients. One capability per
// active SAT gateway request. The gateway never receives the owner's OAuth grant.
import {createHash, randomUUID, timingSafeEqual} from "node:crypto";
const digest = value => createHash("sha256").update(value).digest();
const marker = /\[sat-request:([a-f0-9-]{36})\]/g;

function requireInput(condition) {
  if (!condition) throw Error("UNSUPPORTED_PLAN_INPUT");
}
function text(value) {
  if(typeof value==="string")return value;
  requireInput(Array.isArray(value) && value.every(p=>p.type==="text" && typeof p.text==="string"));
  return value.map(p=>p.text).join("\n");
}

// Translate only supported chat fields. In particular, the client cannot
// supply a provider URL, a credential, an alternative model or hosted tools.
export function planRequest(body,model) {
  requireInput(body.model==="owner-plan" && Array.isArray(body.messages));
  const input=[], instructions=[];
  for(const m of body.messages) {
    const content=text(m.content??"").replace(marker,"");
    if(m.role==="system"||m.role==="developer")instructions.push(content);
    else if(m.role==="tool") {
      requireInput(typeof m.tool_call_id==="string");
      input.push({type:"function_call_output",call_id:m.tool_call_id,output:content});
    } else {
      requireInput(m.role==="assistant"||m.role==="user");
      if(content)input.push({type:"message",role:m.role,content});
      for(const call of m.tool_calls??[]) {
        requireInput(m.role==="assistant" && call.type==="function" && typeof call.id==="string" &&
          typeof call.function?.name==="string" && typeof call.function.arguments==="string");
        input.push({type:"function_call",namespace:"sat",call_id:call.id,name:call.function.name,arguments:call.function.arguments});
      }
    }
  }
  requireInput(input.length>0);
  const request={model,input,instructions:instructions.join("\n")};
  if(body.tools?.length && body.tool_choice!=="none") {
    request.tools=body.tools.map(tool=>{
      requireInput(tool.type==="function" && typeof tool.function?.name==="string");
      const {name,description,parameters}=tool.function;
      return {type:"function",name,description,parameters,strict:false};
    });
    request.parallel_tool_calls=false;
    if(body.tool_choice?.type==="function")request.tool_choice={type:"function",name:body.tool_choice.function.name};
  }
  return request;
}

function completion(response,stream,record) {
  requireInput(response?.status==="completed");
  const {input_tokens:prompt,output_tokens:answer,total_tokens:total}=response.usage??{};
  const valid=n=>Number.isSafeInteger(n) && n>=0;
  const usage=valid(prompt)&&valid(answer)?{prompt_tokens:prompt,completion_tokens:answer,total_tokens:prompt+answer}:undefined;
  const count=valid(total)?total:usage?.total_tokens;
  if(count>0)record?.(count);
  const calls=[],parts=[];
  for(const item of response.output??[]) {
    if(item.type==="message") {
      for(const part of item.content??[])if(part.type==="output_text")parts.push(part.text);
    } else if(item.type==="function_call") {
      requireInput(typeof item.name==="string" && typeof item.arguments==="string" && typeof item.call_id==="string");
      calls.push({...(stream?{index:calls.length}:{}),id:item.call_id,type:"function",
        function:{name:item.name,arguments:item.arguments}});
    }
  }
  requireInput(calls.length||parts.join("").trim());
  const message={role:"assistant",content:parts.join("")||null,...(calls.length?{tool_calls:calls}:{})};
  const finish_reason=calls.length?"tool_calls":"stop";
  const meta={id:"chatcmpl-"+randomUUID(),model:"owner-plan",created:Math.floor(Date.now()/1000)};
  if(!stream)return JSON.stringify({...meta,object:"chat.completion",choices:[{index:0,message,finish_reason}],usage});
  // Buffer to a terminal Responses event before handing any tool call to a gateway.
  const chunk=(delta,reason)=>"data: "+JSON.stringify({...meta,object:"chat.completion.chunk",
    choices:[{index:0,delta,finish_reason:reason}],...(reason?{usage}:{})})+"\n\n";
  return chunk(message,null)+chunk({},finish_reason)+"data: [DONE]\n\n";
}

export function planGateways(plan,env,record) {
  const active=new Map();
  const keys={openclaw:env.SAT_PLAN_CLAW,hermes:env.SAT_PLAN_HERMES};
  const enabled=id=>Boolean(plan && /^[a-f0-9]{64}$/.test(keys[id]??"") && keys.openclaw!==keys.hermes);
  async function dispatch(id,modelId,body,signal,send) {
    if(!enabled(id)||!plan.models().some(m=>m.id===modelId))throw Error("RUNTIME_NOT_CONFIGURED");
    const token=randomUUID();
    const lease={id,model:modelId.slice("chatgpt/".length),session:plan.session(),seen:new Set(),busy:false,
      completed:0,controller:new AbortController()};
    lease.signal=AbortSignal.any([lease.controller.signal,signal]);
    active.set(token,lease);
    try {
      const response=await send({...body,instructions:"[sat-request:"+token+"]\n"+(body.instructions??"")});
      if(lease.error)throw lease.error;
      if(response.ok && !lease.completed)throw Error("RUNTIME_RESULT_UNCONFIRMED");
      return response;
    } finally {
      active.delete(token);
      lease.controller.abort();
    }
  }
  async function handle(req,res,id) {
    const reject=status=>{res.writeHead(status,{"Content-Type":"application/json"});res.end('{"error":{"message":"Plan request unavailable"}}')};
    if(!enabled(id)||req.method!=="POST"||req.headers.origin||
        !timingSafeEqual(digest(req.headers.authorization??""),digest("Bearer "+keys[id])))return reject(403);
    let lease;
    try {
      const chunks=[];
      let size=0;
      for await(const chunk of req) {
        if((size+=chunk.length)>4000000)return reject(413);
        chunks.push(chunk);
      }
      const body=JSON.parse(Buffer.concat(chunks).toString());
      const found=new Set();
      for(const m of body.messages) {
        for(const [,token] of JSON.stringify(m.content??"").matchAll(marker)) {
          if(active.get(token)?.id===id)found.add(active.get(token));
        }
      }
      if(found.size!==1)return reject(403);
      const [candidate]=found;
      if(candidate.busy||candidate.error||candidate.signal.aborted||candidate.seen.size>=13)return reject(409);
      const request=planRequest(body,candidate.model);
      const fingerprint=digest(JSON.stringify(request)).toString("hex");
      if(candidate.seen.has(fingerprint))return reject(409);
      lease=candidate;
      lease.busy=true;
      lease.seen.add(fingerprint);
      const result=await plan.run(request,lease.signal,lease.session);
      const output=completion(result,body.stream===true,record);
      lease.completed++;
      res.writeHead(200,{"Content-Type":body.stream===true?"text/event-stream":"application/json"});
      res.end(output);
    } catch(error) {
      if(lease)lease.error=/^CHATGPT_[A-Z_]+$/.test(error.message)?error:Error("RUNTIME_RESULT_UNCONFIRMED");
      return reject(400);
    } finally { if(lease)lease.busy=false; }
  }
  return {enabled,dispatch,handle};
}
