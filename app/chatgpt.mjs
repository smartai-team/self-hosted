// Opt-in, single-owner loopback installation. Secrets never enter workspace
// settings, provider API key fields, cookies or the model list.
import {createCipheriv, createDecipheriv, createHash, createPublicKey, randomBytes, randomUUID, verify} from "node:crypto";

const issuer = "https://auth.openai.com";
const resource = "https://api.openai.com/v1";

const scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct";
const random = () => randomBytes(32).toString("base64url");
function check(ok) {
  if (!ok) throw Error("CHATGPT_RECONNECT_REQUIRED");
}

function failure(code,status) {
  if (code==="invalid_grant") throw Error("CHATGPT_GRANT_EXPIRED");
  if (code==="subscription_sharing_usage_unavailable" || status===503) throw Error("CHATGPT_USAGE_UNAVAILABLE");
  if (code==="subscription_sharing_user_not_eligible") throw Error("CHATGPT_ACCOUNT_INELIGIBLE");
  if (code==="subscription_sharing_unsupported_capability") throw Error("CHATGPT_UNSUPPORTED_REQUEST");
  if (code==="subscription_sharing_usage_limit_exceeded" || status===429) throw Error("CHATGPT_USAGE_LIMIT");
  throw Error(status===401||status===403?"CHATGPT_RECONNECT_REQUIRED":"RUNTIME_RESULT_UNCONFIRMED");
}

async function checked(send, url, init={}) {
  const response = await send(url, {signal:AbortSignal.timeout(15000), ...init, redirect:"error"});
  if (!response.ok) {
    const data=await response.json().catch(()=>null);
    failure(data?.error?.code??data?.error,response.status);
  }
  return response;
}

async function identity(send, token, client, nonce, refresh=false) {
  check(typeof token==="string");
  const [header,payload,signature,...rest] = token.split(".");
  const decode = s => JSON.parse(Buffer.from(s,"base64url").toString());
  const {alg,kid} = decode(header);
  check(!rest.length && alg === "RS256" && kid);
  const {keys} = await (await checked(send,issuer+"/.well-known/jwks.json")).json();
  const jwk = keys.find(k=>k.kid===kid && k.kty==="RSA" && (!k.use || k.use==="sig"));
  function validate(stage,valid) {
    if(!valid) console.warn(JSON.stringify({event:"plan_identity_rejected",stage,refresh}));
    check(valid);
  }
  validate("signature",jwk && verify("RSA-SHA256", Buffer.from(header+"."+payload),
    createPublicKey({key:jwk,format:"jwk"}),Buffer.from(signature,"base64url")));
  const c = decode(payload);
  validate("issuer",c.iss===issuer);
  // OIDC allows a single audience to be encoded as a string or an array.
  // This client does not trust any other audience.
  const audiences=Array.isArray(c.aud)?c.aud:[c.aud];
  validate("audience",audiences.length===1 && audiences[0]===client);
  validate("authorized_party",c.azp===undefined || c.azp===client);
  validate("expiration",Number.isFinite(c.exp) && c.exp>Date.now()/1000);
  validate("nonce",c.nonce===nonce || (refresh && c.nonce===undefined));
  validate("subject",typeof c.sub==="string" && c.sub);
  console.info(JSON.stringify({event:"plan_identity_verified",refresh,audienceList:Array.isArray(c.aud)}));
  return c.sub;
}

async function exchange(send, fields, previous) {
  const response = await checked(send,issuer+"/api/accounts/oauth/token",{
    method:"POST", body:new URLSearchParams({...fields,resource})
  });
  const data = await response.json();
  const granted = (data.scope ?? previous?.scope ?? "").split(/\s+/);
  check(["offline_access","resource.invoke","chatgpt.tokens.use.direct"].every(s=>granted.includes(s)));
  check(data.access_token && data.refresh_token && data.token_type?.toLowerCase()==="bearer" &&
    Number.isFinite(data.expires_in) && data.expires_in>0);
  return {access:data.access_token, refresh:data.refresh_token, scope:granted.join(" "),
    id:data.id_token, expires:Date.now()+data.expires_in*1000};
}

// Serialize rotating refresh tokens and account changes. The workspace
// already enforces a single writer per data directory.
export function chatGPT(db, secret, send=fetch) {
  if (!secret) return null;
  check(/^[a-f0-9]{64}$/.test(secret));
  const key = Buffer.from(secret,"hex");
  db.exec("CREATE TABLE IF NOT EXISTS plan_connection (id INTEGER PRIMARY KEY, sealed BLOB NOT NULL)");
  const stored = db.prepare("SELECT sealed FROM plan_connection WHERE id=1").get()?.sealed;
  function read(data) {
    const cipher = createDecipheriv("aes-256-gcm",key,data.slice(0,12));
    cipher.setAuthTag(data.slice(12,28));
    return JSON.parse(Buffer.concat([cipher.update(data.slice(28)),cipher.final()]).toString());
  }
  let account = stored ? read(stored) : {host:"urn:uuid:"+randomUUID()};
  function save(value) {
    const iv = randomBytes(12), cipher=createCipheriv("aes-256-gcm",key,iv);
    const bytes=Buffer.concat([cipher.update(JSON.stringify(value)),cipher.final()]);
    db.prepare("INSERT OR REPLACE INTO plan_connection VALUES (1,?)")
      .run(Buffer.concat([iv,cipher.getAuthTag(),bytes]));
    account=value;
  }
  if (!stored) save(account);
  let pending, tail=Promise.resolve();
  function exclusive(work) {
    const task=tail.then(work);
    tail=task.catch(()=>{});
    return task;
  }
  function begin(port=3780) {
    return exclusive(()=>{
      const state=random(), verifier=random(), nonce=random(), browser=random();
      const redirect=new URL("/auth/callback", "http://127.0.0.1:"+port).href;
      pending={state,verifier,nonce,browser,redirect,until:Date.now()+600000};
      const params = new URLSearchParams({
        client_id:account.client||account.issued||"dynamic_agent_client",
        ...(!account.client&&!account.issued?{agent_name_hint:"Smart AI Teams"}:{}),
        ext_agent_host_id:account.host, response_type:"code", redirect_uri:redirect,
        scope:scopes,resource,state,nonce,code_challenge_method:"S256",
        code_challenge:createHash("sha256").update(verifier).digest("base64url")
      });
      return {url:issuer+"/api/accounts/authorize?"+params,
        cookie:"sat_plan="+browser+"; HttpOnly; Path=/auth/callback; SameSite=Lax; Max-Age=600"};
    });
  }
  function finish(params,cookies="") {
    return exclusive(async()=>{
      const p=pending;
      check(p && p.until>Date.now() && params.get("state")===p.state &&
        cookies.split(/;\s*/).includes("sat_plan="+p.browser));
      pending=null;
      const expected=account.client||account.issued;
      const client=params.get("client_id")??expected;
      const code=params.get("code");
      check(!params.has("error") && code && typeof client==="string" && /^[a-zA-Z0-9_-]{1,256}$/.test(client)
        && client!=="dynamic_agent_client" && (!expected||expected===client));
      let tokens;
      try {
        tokens=await exchange(send,{grant_type:"authorization_code",client_id:client,
          code,code_verifier:p.verifier,redirect_uri:p.redirect});
      } catch(error) {
        // A fresh code must use the same issued registration. Never persist
        // a failed code, verifier or identity as a connected account.
        if(error.message==="CHATGPT_GRANT_EXPIRED" && !expected)
          save({host:account.host,issued:client});
        throw error;
      }
      try {
        const sub=await identity(send,tokens.id,client,p.nonce);
        check(!account.sub || account.sub===sub);
        const response=await checked(send,resource+"/models",{headers:{Authorization:"Bearer "+tokens.access}});
        const {models}=await response.json();
        const catalog=models.filter(m=>m.visibility==="list" && typeof m.slug==="string" && /^[a-zA-Z0-9._-]{1,110}$/.test(m.slug))
          .map(m=>({id:"chatgpt/"+m.slug,label:m.display_name||m.slug,configured:true}));
        check(catalog.length);
        const first=!account.client;
        save({host:account.host,client,sub,nonce:p.nonce,tokens,catalog});
        return first;
      } catch(error) {
        // A new installation cannot use a grant that failed validation.
        // Never revoke an active account because a reconnect failed.
        if(!account.tokens) await revoke(client,tokens.refresh);
        throw error;
      }
    });
  }
  async function revoke(client,token) {
    try {
      await checked(send,issuer+"/api/accounts/oauth/revoke",{method:"POST",
        body:new URLSearchParams({token,token_type_hint:"refresh_token",client_id:client})});
      return true;
    } catch {
      console.warn(JSON.stringify({event:"plan_revocation_unconfirmed"}));
      return false;
    }
  }
  function disconnect() {
    return exclusive(async()=>{
      pending=null;
      const {tokens,host,sub,client}=account;
      save({host,sub,client});
      if(!tokens) return false;
      return revoke(client,tokens.refresh);
    });
  }
  async function run(request,signal,expectedSession) {
    const {token,session}=await exclusive(async()=>{
      check(expectedSession===undefined || expectedSession===account.nonce);
      if (account.paused) throw Error("CHATGPT_USAGE_LIMIT");
      check(account.tokens && account.catalog.some(m=>m.id==="chatgpt/"+request.model));
      if(account.tokens.expires-Date.now()<60000) {
        const tokens=await exchange(send,{grant_type:"refresh_token",client_id:account.client,
          refresh_token:account.tokens.refresh},account.tokens);
        // Refresh grants can omit the ID token and nonce. A replacement
        // identity must still match the original verified registration.
        if (tokens.id !== undefined) {
          const sub=await identity(send,tokens.id,account.client,account.nonce,true);
          check(sub===account.sub);
        } else tokens.id=account.tokens.id;
        save({...account,tokens});
      }
      return {token:account.tokens.access,session:account.nonce};
    });
    try {
      return await perform(request,signal,token);
    } catch(error) {
      if(error.message==="CHATGPT_USAGE_LIMIT")await exclusive(()=>{
        if(account.tokens && account.nonce===session) save({...account,paused:true});
      });
      throw error;
    }
  }
  async function perform(request,signal,token) {
    signal.throwIfAborted();
    const body={...request,store:false,stream:true,
      input:typeof request.input==="string"?[{role:"user",content:request.input}]:request.input};
    if(request.tools?.length) {
      body.tools=[{type:"namespace",name:"sat",description:"Workspace tools",tools:request.tools}];
      if(request.tool_choice) body.tool_choice={...request.tool_choice,namespace:"sat"};
    }
    const response=await checked(send,resource+"/responses",{method:"POST",signal,
      headers:{"Content-Type":"application/json",Authorization:"Bearer "+token},body:JSON.stringify(body)});
    let buffer="", size=0;
    const decoder = new TextDecoder();
    for await (const chunk of response.body) {
      size+=chunk.length;
      if(size>16000000) break;
      buffer+=decoder.decode(chunk,{stream:true});
      let end;
      while((end=buffer.indexOf("\n"))!==-1) {
        const line=buffer.slice(0,end).trim();
        buffer=buffer.slice(end+1);
        if(!line.startsWith("data:")||line==="data: [DONE]")continue;
        const event=JSON.parse(line.slice(5));
        if(event.type==="response.completed" && event.response?.status==="completed")return event.response;
        if(["error","response.failed","response.incomplete"].includes(event.type))
          failure(event.response?.error?.code??event.error?.code??event.code);
      }
    }
    throw Error("RUNTIME_RESULT_UNCONFIRMED");
  }
  return {begin,finish,disconnect,run,session:()=>account.nonce,models:()=>account.catalog??[]};
}
