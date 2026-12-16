import {workspaceFiles} from "./workspace-files.mjs";
import {markdown} from "./memory-document.mjs";
import { buildRecords, buildForm } from "./build-records.mjs";
import {chatMemory} from "./chat-memory.mjs";
import {oauthClients} from "./oauth.mjs";
import {project} from "./project.mjs";
import { availableModels } from "../dist/runtime/direct.js";
import { chatActions } from "./chat-actions.mjs";
import { computerSessions } from "./computer.mjs";
import http from "node:http";
import {planGateways} from "./plan-gateways.mjs";
import {chatGPT} from "./chatgpt.mjs";
import {ownerAuth} from "./owner-auth.mjs";
import { createHash, randomUUID } from "node:crypto";
import { readFile } from "node:fs/promises";
import { pathToFileURL } from "node:url";
import {
  createRuntimeRouter,
  isRuntimeId,
  runtimeLabels,
} from "../dist/runtime/engines.js";
import { openWorkspace } from "./store.mjs";
import { acceptsSmsRelay, connectorNames } from "./integrations.mjs";
import { assignedModels, operationSchema, workspaceOperations } from "./operations.mjs";
import { buildBase, buildPage, buildHistory, previewPage, revision } from "./build.mjs";
import { execute } from "./actions.mjs";

const hash = (value) => createHash("sha256").update(value).digest();
const staticFiles = new Map([
  ...["dashboard","chat","build","imagine","factory"].map(path => ["/"+path,["workspace.html","text/html"]]),
  ...["tasks","agents","factories","artifacts","automations","workflows","pulses","skills","connectors"].map(path => ["/"+path,["operations.html","text/html"]]),
  ["/ui.js", ["workspace.js","text/javascript",true]],
  ...["Inter","PlusJakartaSans","PlayfairDisplay"].map(f=>["/"+f+".ttf",[f+".ttf","font/ttf",true]]),
  ["/logo.png", ["logo.png","image/png",true]],
  ["/", ["workspace.html", "text/html"]],
  ["/operations", ["operations.html", "text/html"]],
  ["/operations.js", ["operations.js", "text/javascript"]],
  ["/computer", ["computer.html", "text/html"]],
  ["/computer.js", ["computer.js", "text/javascript"]],
  ["/settings", ["workspace.html", "text/html"]],
  ["/memory.js", ["memory.js", "text/javascript"]],
  ["/build-records.js", ["build-records.js", "text/javascript"]],
  ["/build.js", ["build.js", "text/javascript"]],
  ["/workspace.js", ["workspace.js", "text/javascript"]],
  ["/workspace.css", ["workspace.css", "text/css",true]],
]);
const uuid =
  /^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/i;

// Never silently send a first prompt to a different provider than requested.
export function initialModel(env) {
  const { initial, models } = availableModels(env);
  if (!initial) return null;
  const requested = env.SAT_LIGHTWEIGHT_MODEL;
  if (requested) {
    const id = requested.includes("/") ? requested : "openai/" + requested;
    return initial === id ? id : null;
  }
  if (initial === "openai/gpt-4.1-mini") return initial;
  const providers = new Set(models.filter(m => m.configured).map(m => m.id.split("/")[0]));
  return providers.size === 1 ? initial : null;
}

export function startWorkspace(env = process.env) {
  const localPort = env.SAT_LOCAL_PORT;
  if (localPort !== undefined && (!/^[1-9][0-9]{0,4}$/.test(localPort) || Number(localPort) < 1 || Number(localPort) > 65535))
    throw new Error("Invalid local workspace port");
  const authorizeOwner = ownerAuth(env.SAT_OWNER_TOKEN);
  const workspace = openWorkspace(env.SAT_DATA_DIR || "./workspace-data", env.SAT_CHATGPT_SECRET ? null : initialModel(env));
  const plan=chatGPT(workspace.db,env.SAT_CHATGPT_SECRET);
  const directModels=()=>plan ? {models:plan.models(),initial:plan.models()[0]?.id} : availableModels(env);
  const operations = workspaceOperations(workspace.db);
  const oauth=oauthClients(workspace.db,env);
  const records = buildRecords(workspace);
  const files=project(workspace.db);
  const memory=chatMemory(workspace.db);
  const reviews = chatActions(workspace.db,def=>available(def));
  workspace.db.exec("CREATE TABLE IF NOT EXISTS daily_tokens(day TEXT PRIMARY KEY, tokens INTEGER NOT NULL)");
  const recordTokens = workspace.db.prepare("INSERT INTO daily_tokens VALUES(date('now'), ?) ON CONFLICT(day) DO UPDATE SET tokens=tokens+excluded.tokens");
  const countTokens = tokens => {
    try { recordTokens.run(tokens); }
    catch { console.warn("daily_tokens_write_failed"); }
  };
  const gateways=planGateways(plan,env,countTokens);
  const router = createRuntimeRouter(env, fetch, countTokens, plan, gateways);
  // API credentials are offered only as explicit, owner-saved assignments.
  // Plan connection failures must never select an API key automatically.
  // Keep additional keys in a separate namespace. Removing one must never
  // transfer an existing assignment to another account with the same model.
  const agentEnv={};
  for(const key of ["OPENAI","ANTHROPIC","GEMINI","XAI","MOONSHOT","ZAI","OPENROUTER"]){
    const field=key+"_API_KEY";
    if(env["SAT_AGENT_"+field])agentEnv[field]=env["SAT_AGENT_"+field];
  }
  const apiAgents=createRuntimeRouter(env,fetch,countTokens);
  const extraAgents=createRuntimeRouter(agentEnv,fetch,countTokens);
  const choices = () => [
    ...(plan?.models()??[]).map(m=>({id:m.id,label:"ChatGPT plan · "+(m.label||m.id)})),
    ...availableModels(env).models.filter(m=>m.configured).map(m=>({id:m.id,label:m.id+" · Workspace API key"})),
    ...availableModels(agentEnv).models.filter(m=>m.configured).map(m=>({id:"extra/"+m.id,label:m.id+" · Additional API key"})),
  ];
  const available = def=>assignedModels(def).every(id=>id===undefined||choices().some(m=>m.id===id));
  const computers = computerSessions({ ...router, selectedModel:()=>{
    const state=workspace.settings();
    if((plan||state.runtime==="lightweight")&&state.modelId)return state.modelId;
    const preferred=env.SAT_LIGHTWEIGHT_MODEL||"gpt-4.1-mini";
    return preferred.includes("/")?preferred:"openai/"+preferred;
  }});
  const pending = new Map();
  const options = () =>
    Object.entries(runtimeLabels).map(([id, label]) => ({
      id,
      label,
      configured: router.configured(id),
    }));
  function launch(run, allowActions = false, projectAccess=false,consent) {
    const recall=memory.prepare(run,consent);
    const startChild =
      allowActions && run.feature === "chat"
        ? (feature, brief, operation = null) => {
            if (pending.size >= 8) throw Error("WORKSPACE_BUSY");
            const { added, run: child } = workspace.admitChild(
              run.id,
              feature,
              brief,
              randomUUID(),
              operation,
            );
            if (added) launch(child);
            return {
              id: child.id,
              status: child.status,
              feature: child.feature,
            };
          }
        : undefined;
    const controller = new AbortController();
    pending.set(run.id, controller);
    const started = performance.now();
    console.info(
      JSON.stringify({
        event: "run_started",
        run: run.id,
        feature: run.feature,
        runtime: run.runtime,
      }),
    );
    void execute(
      workspace,
      run,
      router,
      {...env,oauth},
      controller.signal,
      startChild,
      computers,
      {recall,project:projectAccess,packages:env.SAT_MODULE_LIBRARY,apiAgents,extraAgents,available},
    )
      .then(({ text, image }) => {
        const saved=workspace.db
          .prepare(
            "UPDATE runs SET status='complete',result=?,image=? WHERE id=? AND status='running'",
          )
          .run(text, image || null, run.id);
        if(saved.changes && recall){
          try{recall.learn()}catch{console.warn(JSON.stringify({event:"memory_save_failed",run:run.id}))}
        }
      })
      .catch((err) => {
        const code =
          err.name === "TimeoutError"
            ? "RUNTIME_TIMEOUT"
            : err.cause?.code === "ECONNREFUSED"
              ? "RUNTIME_CONNECTION_REFUSED"
              : /^[A-Z][A-Z0-9_]{1,70}$/.test(err.message)
                ? err.message
                : "RUNTIME_FAILED";
        workspace.db
          .prepare(
            "UPDATE runs SET status='attention',error=? WHERE id=? AND status='running'",
          )
          .run(code, run.id);
      })
      .finally(() => {
        pending.delete(run.id);
        const saved = workspace.get(run.id);
        console.info(
          JSON.stringify({
            event: "run_finished",
            run: run.id,
            status: saved.status,
            error: saved.error,
            elapsedMs: Math.round(performance.now() - started),
          }),
        );
      });
  }
  const server = http.createServer(async (req, res) => {
    function reply(code, data) {
      res.writeHead(code, { "Content-Type": "application/json" });
      res.end(JSON.stringify(data));
    }
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("Referrer-Policy", "no-referrer");
    res.setHeader(
      "Content-Security-Policy",
      "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; font-src 'self'; frame-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
    );
    try {
      const path = new URL(req.url, "http://localhost").pathname;
      const localPlan=/^\/internal\/plan\/(openclaw|hermes)\/v1\/chat\/completions$/.exec(path);
      if(localPlan)return await gateways.handle(req,res,localPlan[1]);
      if(req.method==="GET"&&path.startsWith("/oauth/callback/")){
        try{
          const cookie=await oauth.callback(path.slice("/oauth/callback/".length),new URL(req.url,"http://localhost").searchParams,req.headers.cookie,req.headers.host);
          res.writeHead(303,{"Set-Cookie":cookie,Location:"/connectors?linked=1"});return res.end();
        }catch{return reply(400,{error:"OAUTH_CONNECTION_FAILED"})}
      }
      if (req.method === "GET" && path.startsWith("/published/")) {
        const id = path.slice("/published/".length);
        const artifact = uuid.test(id) && operations.get(id);
        if (artifact?.kind !== "artifact" || !artifact.published) return reply(404, { error: "NOT_FOUND" });
        res.writeHead(200, { "Content-Type": "text/plain; charset=utf-8" });
        return res.end(artifact.body);
      }
      const sms = req.method === "POST" && path === "/api/sms/inbound";
      if (sms && !acceptsSmsRelay(req.headers.authorization, env)) return reply(401, { error: "SMS_RELAY_UNAUTHORIZED" });
      const device =
        req.method === "POST" &&
        [
          "/api/computer/next",
          "/api/computer/apply",
          "/api/computer/handoff",
        ].includes(path);
      const token =
        /^Bearer ([A-Za-z0-9_-]{43})$/.exec(
          req.headers.authorization || "",
        )?.[1] || "";
      if (device && !computers.authorize(token))
        return reply(401, { error: "SESSION_EXPIRED" });
      if (
        !device && !sms &&
        !(await authorizeOwner(req.headers.authorization))
      ) {
        res.setHeader("WWW-Authenticate", 'Basic realm="Smart AI Teams", charset="UTF-8"');
        return reply(401, { error: "OWNER_LOGIN_REQUIRED" });
      }

      const browserPort = localPort ? Number(localPort) : server.address()?.port;
      const localHost = browserPort === 80 ? "127.0.0.1" : "127.0.0.1:"+browserPort;
      if (plan && req.method==="GET" && path==="/auth/callback") {
        if(req.headers.host!==localHost)return reply(403,{error:"LOCAL_ONLY"});
        let destination="/settings?plan=failed";
        try{
          const first=await plan.finish(new URL(req.url,"http://localhost").searchParams,req.headers.cookie);
          destination=first?"/settings?plan=welcome":"/settings?plan=connected";
        }catch{/* Never expose callback or token response details. */}
        res.writeHead(303,{Location:destination,"Set-Cookie":"sat_plan=; Max-Age=0; HttpOnly; Path=/auth/callback; SameSite=Lax"});
        return res.end();
      }
      if (req.method === "GET" && staticFiles.has(path)) {
        const [name, type, compiled] = staticFiles.get(path);
        const data = await readFile(
          new URL((compiled ? "../dist/web/" : "./public/") + name, import.meta.url),
        );
        res.writeHead(200, { "Content-Type": type + "; charset=utf-8" });
        return res.end(data);
      }
      if(req.method==="GET"&&path==="/api/chat/memory"){
        const {runtime,modelId}=workspace.settings();
        return reply(200,runtime==="lightweight"&&modelId?memory.read(modelId):null);
      }
      if(req.method==="GET"&&path==="/api/project")return reply(200,files.list());
      if(req.method==="GET"&&path==="/api/project/file"){
        try{return reply(200,files.get(new URL(req.url,"http://localhost").searchParams.get("path"))??null)}
        catch{return reply(400,{error:"INVALID_FILE"})}
      }
      if(req.method==="GET"&&path==="/api/connectors"){
        try{return reply(200,oauth.catalog(await connectorNames(env.SAT_CONNECTORS_FILE)))}
        catch{return reply(503,{error:"CONNECTOR_CONFIG_UNAVAILABLE"})}
      }
      if (req.method === "GET" && path === "/api/connector-names") {
        try {
          const names=await connectorNames(env.SAT_CONNECTORS_FILE);
          return reply(200,{names:[...names.filter(id=>!oauth.has(id)),...oauth.catalog(names).filter(c=>c.status==="connected").map(c=>c.id)]});
        }
        catch { return reply(503, { error: "CONNECTOR_CONFIG_UNAVAILABLE" }); }
      }
      function rankedOperations() {
        const rows = operations.list();
        const scores = new Map();
        const recent = workspace.db.prepare("SELECT json_extract(operation,'$.id') AS id FROM runs WHERE feature='delegation' ORDER BY rowid DESC LIMIT 100").all();
        recent.forEach(({id}, index) => scores.set(id,(scores.get(id) || 0) + 1/(1+index/10)));
        const agents = rows.filter(row=>row.kind==="delegation").sort((a,b)=>(scores.get(b.id)||0)-(scores.get(a.id)||0));
        let index=0;
        return rows.map(row=>row.kind==="delegation"?agents[index++]:row);
      }
      if (req.method === "GET" && path === "/api/operations")
        return reply(200, { agentModels:choices(), activeDelegations: workspace.db.prepare(`
          SELECT parent.id, json_extract(parent.operation,'$.name') AS name, json_extract(child.operation,'$.role') AS role
          FROM runs child JOIN runs parent ON parent.id=json_extract(child.operation,'$.parent')
          WHERE child.feature='agent' AND child.status='running' AND parent.status='running' AND parent.feature='delegation'
          ORDER BY child.rowid DESC LIMIT 1`).all(), dailyTokens: workspace.db.prepare("SELECT day,tokens FROM daily_tokens WHERE day >= date('now','-6 days') ORDER BY day").all(), entries: rankedOperations(), schedules: workspace.db.prepare("SELECT * FROM timers ORDER BY next").all() });
      if (req.method === "GET" && path === "/api/computer/config") {
        const port = Number(env.SAT_VIEW_PORT);
        return reply(200, {
          viewerPort:
            Number.isInteger(port) && port > 0 && port <= 65535 ? port : null,
        });
      }
      if (req.method === "GET" && path === "/api/computer/sessions")
        return reply(200, computers.list());
      if (req.method === "GET" && path === "/api/workspace") {
        const feature = new URL(req.url, "http://localhost").searchParams.get("feature");
        const builds = feature === "build";
        const runs = workspace.db
          .prepare(
            "SELECT id,feature,runtime,prompt,status,error,json_extract(operation,'$.agentModel') AS agentModel FROM runs " +
              (feature === "imagine" ? "WHERE feature='imagine' ORDER BY rowid DESC" :
                (builds ? "WHERE feature='build' " : "") + "ORDER BY rowid DESC LIMIT 50"),
          )
          .all();
        return reply(200, {
          ...workspace.settings(),
          direct:directModels(),
          plan:plan ? {connected:plan.models().length>0} : undefined,
          options: options(),
          restartable: workspace.db
            .prepare(
              "SELECT id,feature,runtime,prompt FROM runs WHERE status='running' AND feature NOT IN ('imagine','agent') AND (feature!='build' OR json_extract(operation,'$.buildBase') IS NULL) AND runtime!=(SELECT runtime FROM settings WHERE singleton=1) ORDER BY rowid",
            )
            .all(),
          runs,
        });
      }
      if (req.method === "GET" && path === "/api/build/records") {
        const params = new URL(req.url, "http://localhost").searchParams;
        try {
          return reply(200, records.list(params.get("build") || "",
            params.has("before") ? Number(params.get("before")) : undefined));
        } catch (error) {
          if (error.message === "FORM_UNAVAILABLE") return reply(404, { error: error.message });
          if (error.message === "INVALID_CURSOR") return reply(400, { error: error.message });
          throw error;
        }
      }
      const artifact = path.match(
        /^\/api\/runs\/([0-9a-f-]+)(?:\/(image|preview|source))?$/i,
      );
      if (req.method === "GET" && artifact) {
        const run = workspace.get(artifact[1]);
        if (!run) return reply(404, { error: "RUN_NOT_FOUND" });
        if (!artifact[2] && run.feature === "build")
          return reply(200, {
            ...run, versions: buildHistory(workspace, run), form: buildForm(workspace, run),
            originalBrief: run.operation?.buildRoot ? workspace.get(run.operation.buildRoot).prompt : undefined,
          });
        if (!artifact[2]) return reply(200, run.feature === "chat"
          ? { ...run, actions: reviews.list(run.id),
              tools: workspace.db.prepare("SELECT tool,status,elapsed FROM tool_history WHERE run=? ORDER BY id").all(run.id)
            } : run);
        if (run.status !== "complete")
          return reply(409, { error: "RUN_INCOMPLETE" });
        if (artifact[2] === "source" && run.feature === "build") {
          res.writeHead(200, {
            "Content-Type": "text/plain; charset=utf-8",
            "Content-Disposition": 'attachment; filename="build-' + run.id + '.html.txt"',
          });
          return res.end(run.result);
        }
        if (artifact[2] === "preview" && run.feature === "build") {
          res.setHeader(
            "Content-Security-Policy",
            "sandbox; default-src 'none'; style-src 'unsafe-inline'; img-src data:; frame-ancestors 'self'; form-action 'none'; base-uri 'none'",
          );
          res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
          return res.end(previewPage(run.result));
        }
        if (artifact[2] === "image" && run.feature === "imagine") {
          const { image } = workspace.db
            .prepare("SELECT image FROM runs WHERE id=?")
            .get(run.id);
          res.writeHead(200, { "Content-Type": "image/png" });
          return res.end(image);
        }
        return reply(404, { error: "ARTIFACT_NOT_FOUND" });
      }
      if (
        req.method !== "POST" ||
        ![
          "/api/oauth/begin","/api/oauth/disconnect",
          "/api/plan/begin","/api/plan/disconnect",
          "/api/project/save","/api/project/delete",
          "/api/runtime",
          "/api/chat/review","/api/chat/memory",
          "/api/sms/inbound",
          "/api/operations/save",
          "/api/operations/delete",
          "/api/operations/run",
          "/api/operations/schedule",
          "/api/operations/unschedule",
          "/api/build/source",
          "/api/build/records",
          "/api/runs",
          "/api/runs/restart",
          "/api/computer/pair",
          "/api/computer/result",
          "/api/computer/revoke",
          "/api/computer/next",
          "/api/computer/apply",
          "/api/computer/handoff",
        ].includes(path)
      )
        return reply(404, { error: "NOT_FOUND" });
      if (
        !device &&
        req.headers.origin &&
        !["https://" + req.headers.host, "http://" + req.headers.host].includes(
          req.headers.origin,
        )
      )
        return reply(403, { error: "ORIGIN_REJECTED" });
      if (
        (!device && req.headers["sec-fetch-site"] === "cross-site") ||
        req.headers["content-type"]?.split(";")[0] !== "application/json"
      )
        return reply(403, { error: "JSON_REQUIRED" });
      let size = 0;
      const chunks = [];
      for await (const chunk of req) {
        size += chunk.length;
        if (size > (path === "/api/build/source" ? 1250000 : device && path === "/api/computer/next" ? 1100000 : path==="/api/project/save"?400000:32000))
          return reply(413, { error: "REQUEST_TOO_LARGE" });
        chunks.push(chunk);
      }
      let body;
      try {
        body = JSON.parse(Buffer.concat(chunks).toString());
      } catch {
        return reply(400, { error: "INVALID_JSON" });
      }
      if (!body || typeof body !== "object")
        return reply(400, { error: "INVALID_REQUEST" });
      if(path==="/api/plan/begin" || path==="/api/plan/disconnect"){
        if(!plan || req.headers.host!==localHost || req.headers.origin!=="http://"+localHost)
          return reply(403,{error:"LOCAL_ONLY"});
        if(path==="/api/plan/disconnect")return reply(200,{revoked:await plan.disconnect()});
        const {url,cookie}=await plan.begin(browserPort);
        res.setHeader("Set-Cookie",cookie);
        return reply(200,{url});
      }
      if (sms) {
        if (body.from !== env.SAT_SMS_OWNER_NUMBER || typeof body.id !== "string" ||
            !/^[A-Za-z0-9_-]{1,96}$/.test(body.id) || typeof body.text !== "string" || !body.text.trim() || body.text.length > 1600)
          return reply(400, { error: "INVALID_SMS" });
        // Stable workspace-local ID for retried deliveries from the trusted relay.
        const hex = hash("sms:" + body.id).toString("hex");
        const id = [hex.slice(0,8), hex.slice(8,12), "4" + hex.slice(13,16), "8" + hex.slice(17,20), hex.slice(20,32)].join("-");
        const existing = workspace.get(id);
        if (existing && (existing.feature !== "sms" || existing.prompt !== body.text)) return reply(409, { error: "REQUEST_ID_IN_USE" });
        if (!existing && pending.size >= 8) return reply(429, { error: "WORKSPACE_BUSY" });
        const { added, run } = workspace.admit(id, "sms", body.text, { kind: "sms" });
        if (!run) return reply(409, { error: "SELECT_RUNTIME_FIRST" });
        if (added) launch(run);
        return reply(added ? 202 : 200, { id, status: run.status });
      }
      if(path==="/api/chat/memory"){
        const {runtime,modelId}=workspace.settings();
        if(runtime!=="lightweight"||!modelId)return reply(409,{error:"MODEL_CHANGED"});
        if(body.change?.action==="previewMount"){
          if(body.model!==modelId || body.revision!==memory.read(modelId).revision)return reply(409,{error:"MEMORY_CHANGED"});
          try {
            const raw=await workspaceFiles(env.SAT_AGENT_WORKSPACE||"./workspace").previewMemory();
            const parsed=markdown.safeParse(raw.replace(/^\uFEFF/,"").replaceAll("\r\n","\n"));
            if (!parsed.success) return reply(400,{error:"CHECK_MEMORY_SIZE_AND_REMOVE_SENSITIVE_DETAILS"});
            return reply(200,{markdown:parsed.data});
          } catch { return reply(400,{error:"MEMORY_FILE_UNAVAILABLE"}); }
        }
        try{return reply(200,memory.change(modelId,body))}
        catch(e){
          if(["MEMORY_CHANGED","MEMORY_FULL"].includes(e.message))return reply(409,{error:e.message});
          return reply(400,{error:"CHECK_NOTE_LENGTH_AND_REMOVE_SENSITIVE_DETAILS"});
        }
      }
      if (path === "/api/chat/review" && req.method === "POST") {
        if (!uuid.test(body.id) || typeof body.approve !== "boolean")
          return reply(400, { error: "INVALID_REVIEW" });
        try {
          return reply(200, reviews.resolve(body.id, body.approve));
        } catch (error) {
          return reply(409, { error: ["WORK_CHANGED", "SCHEDULE_CHANGED","AGENT_MODEL_UNAVAILABLE"].includes(error.message)
            ? error.message : "REVIEW_UNAVAILABLE" });
        }
      }
      if (path.startsWith("/api/operations/")) {
        if (!uuid.test(body.id)) return reply(400, { error: "INVALID_ID" });
        try {
          if (path.endsWith("/unschedule")) {
            workspace.db.prepare("DELETE FROM timers WHERE id=?").run(body.id);
            return reply(200, { ok: true });
          }
          if (path.endsWith("/save") || path.endsWith("/delete")) {
            if (!Number.isSafeInteger(body.revision) || body.revision < 0) return reply(400, { error: "INVALID_REVISION" });
            if (path.endsWith("/delete")) { operations.remove(body.id, body.revision); return reply(200, { ok: true }); }
            const def=operationSchema.parse(body.value);
            if(!available(def))return reply(409,{error:"AGENT_MODEL_UNAVAILABLE"});
            return reply(200, operations.save(body.id, body.revision, def));
          }
          if (!uuid.test(body.operation) || typeof body.brief !== "string" || !body.brief.trim() || body.brief.length > 6000)
            return reply(400, { error: "INVALID_BRIEF" });
          if (path.endsWith("/schedule")) {
            const existing=workspace.db.prepare("SELECT operation,brief,minutes FROM timers WHERE id=?").get(body.id);
            if(existing){
              if(existing.operation!==body.operation||existing.brief!==body.brief||existing.minutes!==body.minutes)
                return reply(409,{error:"REQUEST_ID_IN_USE"});
              return reply(200,{id:body.id});
            }
            const def=operations.get(body.operation);
            if(!operations.runnable(def))return reply(404,{error:"OPERATION_UNAVAILABLE"});
            if((assignedModels(def).some(Boolean)||body.revision!==undefined)&&body.revision!==def.revision)
              return reply(409,{error:"AGENT_CHANGED_RELOAD"});
            if(!available(def))return reply(409,{error:"AGENT_MODEL_UNAVAILABLE"});
            if (!workspace.settings().runtime) return reply(409, { error: "SELECT_RUNTIME_FIRST" });
            operations.schedule(body.id, body.operation, body.brief, body.minutes);
            return reply(200, { id: body.id });
          }
          const previous = workspace.get(body.id);
          if (previous) {
            if (previous.operation?.id !== body.operation || previous.prompt !== body.brief)
              return reply(409, { error: "REQUEST_ID_IN_USE" });
            return reply(200, previous);
          }
          const def = operations.get(body.operation);
          if (!operations.runnable(def)) return reply(404, { error: "OPERATION_UNAVAILABLE" });
          if((assignedModels(def).some(Boolean)||body.revision!==undefined)&&body.revision!==def.revision)return reply(409,{error:"AGENT_CHANGED_RELOAD"});
          if(!available(def))return reply(409,{error:"AGENT_MODEL_UNAVAILABLE"});
          if (pending.size >= 8) return reply(429, { error: "WORKSPACE_BUSY" });
          const { run } = workspace.admit(body.id, def.kind, body.brief, def);
          if (!run) return reply(409, { error: "SELECT_RUNTIME_FIRST" });
          launch(run);
          return reply(202, run);
        } catch (e) {
          if (e.name === "ZodError") return reply(400, { error: "INVALID_DEFINITION" });
          if (["STOP_SCHEDULE_BEFORE_MODEL_CHANGE", "KIND_CHANGED", "REVISION_CHANGED", "OPERATION_UNAVAILABLE", "INVALID_INTERVAL", "REQUEST_ID_IN_USE"].includes(e.message))
            return reply(409, { error: e.message });
          throw e;
        }
      }
      if (path.startsWith("/api/computer/")) {
        try {
          if (path === "/api/computer/result") {
            if (typeof body.id !== "string" || !uuid.test(body.id) || typeof body.result !== "string" ||
                !body.result.trim() || body.result.length > 4000) return reply(400, { error: "INVALID_RESULT" });
            const saved = workspace.saveMacResult(body.id, body.result.trim());
            return reply(saved ? 200 : 409, saved ? { id: body.id } : { error: "RESULT_ID_CONFLICT" });
          }
          if (path.endsWith("/pair"))
            return reply(201, computers.pair(body.surface));
          if (path.endsWith("/revoke")) {
            computers.revoke(body.id);
            return reply(200, { ok: true });
          }
          if (path.endsWith("/handoff"))
            return reply(200, computers.handoff(token, body.finish));
          if (path.endsWith("/next"))
            return reply(200, await computers.next(token, body));
          return reply(200, computers.consume(token, body.id));
        } catch (error) {
          const code = /^[A-Z0-9_]+$/.test(error.message)
            ? error.message
            : "COMPUTER_REQUEST_FAILED";
          return reply(code === "SESSION_EXPIRED" ? 401 : 409, { error: code });
        }
      }
      if (path === "/api/runs/restart") {
        if (
          !uuid.test(body.original) ||
          !isRuntimeId(body.runtime) ||
          !Number.isSafeInteger(body.revision)
        )
          return reply(400, { error: "INVALID_RESTART" });
        try {
          const { added, run } = workspace.restart(
            body.original,
            randomUUID(),
            body.runtime,
            body.revision,
          );
          if (added) {
            pending.get(body.original)?.abort();
            launch(run);
          }
          return reply(added ? 202 : 200, run);
        } catch (error) {
          if (error.message === "RUN_NOT_FOUND")
            return reply(404, { error: error.message });
          if (
            [
              "RUN_ALREADY_RESTARTED",
              "RUN_NO_LONGER_ELIGIBLE",
              "SETTINGS_CHANGED",
            ].includes(error.message)
          )
            return reply(409, { error: error.message });
          throw error;
        }
      }
      if(path==="/api/oauth/begin"||path==="/api/oauth/disconnect"){
        if(!oauth.has(body.id)||req.headers.origin!==env.SAT_PUBLIC_ORIGIN)return reply(403,{error:"OAUTH_ORIGIN_REQUIRED"});
        if(path.endsWith("disconnect")){oauth.disconnect(body.id);return reply(200,{ok:true})}
        const {cookie,url}=oauth.begin(body.id);
        res.setHeader("Set-Cookie",cookie);return reply(200,{url});
      }
      if(path==="/api/project/save"||path==="/api/project/delete"){
        try{return reply(200,files.change(body,"owner",path.endsWith("delete")))}
        catch(e){return reply(409,{error:["REVISION_CHANGED","PROJECT_FULL"].includes(e.message)?e.message:"INVALID_FILE"})}
      }
      if (path === "/api/build/records") {
        try { return reply(200, records.save(body)); }
        catch (error) {
          if (error.message === "INVALID_RECORD") return reply(400, { error: error.message });
          if (["FORM_UNAVAILABLE", "RECORD_CHANGED", "COLLECTION_FULL"].includes(error.message))
            return reply(409, { error: error.message });
          throw error;
        }
      }
      if (path === "/api/build/source") {
        if (typeof body.id !== "string" || !uuid.test(body.id) ||
            typeof body.buildBase !== "string" || !uuid.test(body.buildBase))
          return reply(400, { error: "INVALID_BUILD_EDIT" });
        const base = buildBase(workspace, body.buildBase);
        if (!base) return reply(409, { error: "BUILD_BASE_UNAVAILABLE" });
        let html;
        try { html = await buildPage(body.id, body.source); }
        catch (error) {
          return reply(400, { error: error.message === "BUILD_TOO_LARGE" ? error.message : "BUILD_INVALID_HTML" });
        }
        const previous = workspace.get(body.id);
        if (previous) {
          if (previous.operation?.localEdit && previous.operation.buildBase === base.id && previous.result === html)
            return reply(200, { id: previous.id });
          return reply(409, { error: "REQUEST_ID_IN_USE" });
        }
        const edit = revision(workspace, base, true);
        workspace.db.prepare(`INSERT INTO runs(id,feature,prompt,runtime,revision,status,result,operation)
          VALUES(?, 'build', ?, 'local', ?, 'complete', ?, ?)`)
          .run(body.id, "Source edit · " + workspace.get(edit.buildRoot).prompt.slice(0,120),
            workspace.settings().revision, html, JSON.stringify(edit));
        return reply(201, { id: body.id });
      }
      if (path === "/api/runtime") {
        if (!isRuntimeId(body.runtime) || !Number.isSafeInteger(body.revision))
          return reply(400, { error: "INVALID_RUNTIME" });
        if (!router.configured(body.runtime))
          return reply(409, { error: "RUNTIME_NOT_CONFIGURED" });
        const direct=directModels();
        const modelId=(plan||body.runtime==="lightweight")?body.modelId??direct.initial:null;
        if((plan||body.runtime==="lightweight")&&!direct.models.some(m=>m.id===modelId&&m.configured))
          return reply(409,{error:"MODEL_UNAVAILABLE"});
        if (!workspace.select(body.runtime, body.revision, modelId))
          return reply(409, { error: "SETTINGS_CHANGED" });
        return reply(200, workspace.settings());
      }
      if (
        typeof body.id !== "string" || !uuid.test(body.id) ||
        !["chat", "build", "imagine", "factory"].includes(body.feature) ||
        typeof body.prompt !== "string" ||
        !body.prompt.trim() ||
        body.prompt.length > 6000
      )
        return reply(400, { error: "INVALID_RUN" });
      const prompt = body.prompt.trim();
      if (!workspace.get(body.id) && pending.size >= 8)
        return reply(429, { error: "WORKSPACE_BUSY" });
      if (
        body.feature === "chat" &&
        !workspace.get(body.id) &&
        workspace.db
          .prepare(
            "SELECT 1 FROM runs WHERE feature='chat' AND status='running'",
          )
          .get()
      )
        return reply(409, { error: "CHAT_IN_PROGRESS" });
      if(body.feature==="chat" && body.memory && !workspace.get(body.id)){
        const {modelId,runtime}=workspace.settings();
        if(runtime!=="lightweight"||!modelId||body.memory.model!==modelId||
           body.memory.revision!==memory.read(modelId).revision)return reply(409,{error:"MEMORY_CHANGED_REFRESH_FIRST"});
      }
      let edit = null;
      if (body.buildBase !== undefined) {
        if (body.feature !== "build" || typeof body.buildBase !== "string" || !uuid.test(body.buildBase))
          return reply(400, { error: "INVALID_BUILD_EDIT" });
        const base = buildBase(workspace, body.buildBase);
        if (!base) return reply(409, { error: "BUILD_BASE_UNAVAILABLE" });
        const setting = workspace.settings();
        if (!workspace.get(body.id) && (setting.runtime !== "lightweight" ||
            !setting.modelId || setting.revision !== body.settingsRevision))
          return reply(409, { error: "CHECK_LIGHTWEIGHT_SETTINGS" });
        edit = revision(workspace, base, false);
      }
      const { added, run } = workspace.admit(body.id, body.feature, prompt, edit);
      if (!run) return reply(409, { error: "SELECT_RUNTIME_FIRST" });
      if (run.prompt !== prompt || run.feature !== body.feature ||
          run.operation?.buildBase !== body.buildBase || run.operation?.localEdit)
        return reply(409, { error: "REQUEST_ID_IN_USE" });
      if (added) launch(run, body.allowActions === true, ["chat","build"].includes(body.feature)&&!edit&&body.allowProject===true,body.memory);
      return reply(added ? 202 : 200, run);
    } catch {
      return reply(500, { error: "WORKSPACE_ERROR" });
    }
  });
  const clock = setInterval(() => {
    if (pending.size >= 8 || !workspace.settings().runtime) return;
    try {
      const due = operations.tick(workspace.admit);
      if (due) launch(due);
    } catch {
      console.error(JSON.stringify({ event: "schedule_admission_failed" }));
    }
  }, 10000);
  clock.unref();
  server.on("close", () => {
    clearInterval(clock);
    if (!pending.size) workspace.close();
  });
  server.listen(Number(env.PORT || 3780), env.SAT_BIND || "127.0.0.1");
  return server;
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href)
  startWorkspace();
