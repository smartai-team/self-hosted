import { setupMemory } from "./memory.js";
import { showBuild } from "./build.js";
const $ = (id) => document.getElementById(id);
const memory=setupMemory(api);
let state;
let showHistory = false;
let monitoring;
let displayRequest = 0;
let restartChoice;
const names = {
  chat: "Chat", agent: "Subagent", sms: "SMS draft", connector: "Connector", workflow: "Workflow", skill: "Skill", delegation: "Agent handoff", pulse: "Pulse",
  build: "Build",
  imagine: "Imagine",
  factory: "Factory",
};
const descriptions = {
  openclaw: "Uses your OpenClaw gateway.",
  hermes: "Uses your Hermes Agent server.",
  lightweight: "Uses the provider you choose. No agent gateway needed.",
};
async function api(path, body) {
  const res = await fetch(
    path,
    body
      ? {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(body),
        }
      : {},
  );
  if (!res.ok) {
    const data = await res.json();
    throw Error(
      (data.error || "REQUEST_FAILED").toLowerCase().replaceAll("_", " "),
    );
  }
  return res.json();
}
function report(err) {
  $("status").textContent = err.message;
}
function runtimeName(id) {
  return state.options.find((r) => r.id === id)?.label || id;
}
function listRestarts() {
  const list = $("restart-list");
  list.replaceChildren();
  $("restart-panel").hidden = !state.restartable.length;
  for (const run of state.restartable) {
    const row = document.createElement("div");
    const label = document.createElement("p");
    label.textContent =
      names[run.feature] +
      " on " +
      runtimeName(run.runtime) +
      " · " +
      run.prompt;
    const button = document.createElement("button");
    button.textContent = "Restart on " + runtimeName(state.runtime) + "…";
    button.onclick = () => {
      restartChoice = {
        original: run.id,
        runtime: state.runtime,
        revision: state.revision,
      };
      $("restart-heading").textContent =
        "Restart this " +
        names[run.feature] +
        " on " +
        runtimeName(state.runtime) +
        "?";
      $("restart-brief").textContent = run.prompt;
      $("restart-impact").textContent =
        "The workspace will stop waiting for " +
        runtimeName(run.runtime) +
        " and send the original brief to " +
        runtimeName(state.runtime) +
        ". " +
        (run.feature === "factory"
          ? "The Factory starts again at its first step. Completed steps may repeat. "
          : "The new attempt starts from the beginning. ") +
        (run.feature === "chat"
          ? "Any SAT runs already started by this chat continue independently. "
          : "") +
        "The original attempt stays in your history.";
      $("restart-dialog").showModal();
      $("keep-running").focus();
    };
    row.append(label, button);
    list.append(row);
  }
}
$("keep-running").onclick = () => $("restart-dialog").close();
$("confirm-restart").onclick = async () => {
  if (!restartChoice) return;
  const choice = restartChoice;
  restartChoice = null;
  $("restart-dialog").close();
  try {
    const run = await api("/api/runs/restart", choice);
    if (location.pathname === "/settings") {
      location.assign("/?run=" + run.id);
      return;
    }
    await load();
    await show(run.id);
  } catch (err) {
    report(err);
    await load();
  }
};
$("connect-plan").onclick=async event=>{
  event.target.disabled=true;
  try { location.assign((await api("/api/plan/begin",{})).url); }
  catch(error){ report(error); event.target.disabled=false; }
};
$("disconnect-plan").onclick=async event=>{
  event.target.disabled=true;
  try {
    const result=await api("/api/plan/disconnect",{});
    await load();
    $("status").textContent=result.revoked ? "Disconnected." :
      "Disconnected locally. Revocation was not confirmed. Check connected apps in ChatGPT settings.";
  }catch(error){report(error)}
  finally{event.target.disabled=false}
};
$("plan-ok").onclick=()=>$("plan-welcome").close();
async function load() {
  state = await api(["build","imagine"].includes(route) ? "/api/workspace?feature="+route : "/api/workspace");
  listRestarts();
  const setup = !state.runtime || ((state.plan||state.runtime==="lightweight")&&!state.direct.models.some(m=>m.id===state.modelId&&m.configured)) || location.pathname === "/settings";
  $("setup").hidden = !setup;
  $("workspace").hidden = setup || route === "dashboard";
  $("plan-badge").hidden=!state.plan?.connected;
  if (!setup && route === "dashboard") return;
  if(state.plan && setup) {
    const connected=state.plan.connected;
    const outcome=new URLSearchParams(location.search).get("plan");
    if(outcome)history.replaceState(null,"",location.pathname);
    $("setup-title").textContent="Connect your ChatGPT plan";
    $("plan").hidden=false;
    $("disconnect-plan").hidden=!connected;
    $("connect-plan").textContent=connected?"Reconnect ChatGPT":"Continue with ChatGPT";
    $("runtime-form").hidden=!connected;
    $("plan-notice").textContent=connected?
      "Using ChatGPT plan. Eligible requests, including scheduled runs, use your plan or credits.":
      "Sign in to use your ChatGPT plan or credits. Then choose a runtime and model.";
    if(outcome==="failed") $("status").textContent="Connection failed. Check plan access and sign in again with the original account.";
    if(!connected)return;
    if(outcome==="welcome") $("plan-welcome").showModal();
  }
  if (setup) {
    $("setup-title").textContent = state.plan ? "ChatGPT plan" : state.runtime
      ? "Runtime settings"
      : "Choose your runtime";
    const choices = $("choices");
    choices.querySelectorAll("label").forEach((e) => e.remove());
    for (const option of state.options) {
      if(state.plan && !option.configured)continue;
      const label = document.createElement("label");
      const input = document.createElement("input");
      input.type = "radio";
      input.name = "runtime";
      input.value = option.id;
      input.required = true;
      input.disabled = !option.configured;
      input.checked = option.id === state.runtime || Boolean(!state.runtime && state.plan && option.id==="lightweight");
      label.append(input, option.label);
      const info = document.createElement("small");
      info.textContent =
        " " +
        descriptions[option.id] +
        (option.configured
          ? ""
          : " Configure its server credentials to enable it.");
      label.append(info);
      choices.append(label);
    }
    const picker=$("direct-model");
    picker.replaceChildren(...state.direct.models.map(({id,configured,label})=>{
      const option=new Option((label||id)+(configured?"":" · key required"),id);
      option.disabled=!configured;
      return option;
    }));
    if(state.plan)$("direct-label").querySelector("small").textContent="Your selected runtime sends workspace context to OpenAI. Eligible requests use your ChatGPT plan or credits.";
    picker.value=state.direct.models.some(m=>m.id===state.modelId&&m.configured)?state.modelId:state.direct.initial||"";
    choices.onchange=()=>{$("direct-label").hidden=!state.plan && choices.querySelector("input:checked")?.value!=="lightweight"};
    choices.onchange();
    return;
  }
  if(state.runtime==="lightweight"&&state.modelId)await memory.refresh();
  updateActionControl();
  $("active").textContent = state.plan ? runtimeName(state.runtime)+" · "+state.modelId : state.runtime==="lightweight" ? state.modelId||state.direct.initial : runtimeName(state.runtime);
  showRuns();
}
function showRuns() {
  if (route === "imagine") {
    $("imagine-tabs").hidden = false;
    $("composer-tab").setAttribute("aria-pressed",String(!showHistory));
    $("history-tab").setAttribute("aria-pressed",String(showHistory));
    $("run-form").hidden = $("creation-title").hidden = showHistory;
    $("recent-title").textContent = showHistory ? "Generations" : "Recent Generations";
    $("recent-title").style.textAlign = "center";
  }
  $("runs").replaceChildren();
  $("runs").classList.toggle("gallery",route==="imagine");
  for (const run of state.runs) {
    if (route==="imagine" && !showHistory && $("runs").childElementCount >= 4) break;
    if (["build","imagine","factory"].includes(route) && route === $("feature").value && run.feature !== route) continue;
    const button = document.createElement("button");
    button.textContent =
      names[run.feature] +
      " · " +
      (run.feature === "imagine"
        ? "Image provider"
        : billingLabel(run.agentModel)||runtimeName(run.runtime)) +
      " · " +
      run.status +
      " · " +
      run.prompt;
    if(route==="imagine" && run.feature==="imagine" && run.status==="complete"){
      const image=document.createElement("img");
      image.loading="lazy";image.alt="";image.src="/api/runs/"+run.id+"/image";
      button.prepend(image);
    }
    button.onclick = () => {
      history.pushState(null, "", location.pathname+"?run="+run.id);
      show(run.id).catch(report);
    };
    $("runs").append(button);
  }
}
function billingLabel(id){
  if(!id||!id.includes("/"))return id;
  if(id.startsWith("extra/"))return id.slice(6)+" · Additional API key";
  if(id.startsWith("chatgpt/"))return id.slice(8)+" · ChatGPT plan";
  return id+" · Workspace API key";
}
function showAction(box, run, action) {
  const p = action.payload;
  const label = document.createElement("p");
  box.append(label);
  if (action.status === "saved") {
    label.textContent = (p.created ? "Created " : "Updated ") + action.kind + " · " + p.value.name;
    return;
  }
  const publish = action.kind === "publish";
  const title = publish ? "Publish " : p.previous ? "Change schedule for " : "Schedule ";
  label.textContent = title + p.name + " · " + action.status;
  if (action.status === "approved" && publish) {
    const link = document.createElement("a");
    link.href = "/published/" + p.operation;
    link.textContent = "Open public link";
    box.append(link);
  }
  if (action.status !== "pending" || run.status !== "complete") return;
  const preview = document.createElement("pre");
  preview.textContent = publish
    ? "Anyone with the link can read this text without signing in.\n\n" + p.body
    : (p.previous ? "Previously every " + p.previous.minutes + " minutes. " : "") +
      "Run every " + p.minutes + " minutes, starting one interval after approval. " +
      (p.models?.length?"Models used for this run include "+p.models.map(billingLabel).join(", ")+". ":"")+
      "Each run may incur AI charges. Stop it in Work and automations.\n\n" + p.brief;
  box.append(preview);
  for (const approve of [true, false]) {
    const button = document.createElement("button");
    button.textContent = approve ? (publish ? "Publish publicly" : "Approve schedule") : "Decline";
    button.onclick = async () => {
      button.disabled = true;
      try {
        await api("/api/chat/review", { id: action.id, approve });
        if (box.contains(button)) await show(run.id);
      } catch (err) { report(err); button.disabled = false; }
    };
    box.append(button);
  }
}
async function show(id) {
  const version = ++displayRequest;
  clearTimeout(monitoring);
  const run = await api("/api/runs/" + id);
  if (version !== displayRequest) return;
  const box = $("detail");
  box.replaceChildren();
  const title = document.createElement("h2");
  title.textContent = run.prompt;
  box.append(title);
  if(run.operation?.agentModel){
    const model=document.createElement("small");
    model.textContent=run.operation.name+" · "+billingLabel(run.operation.agentModel)+" · Lightweight";
    box.append(model);
  }
  box.scrollIntoView({block:"nearest"});
  if (run.feature === "build") {
    showBuild(box, run, state, api, (next) => {
      history.pushState(null, "", location.pathname + "?run=" + next);
      show(next).catch(report);
    }, report);
  }
  if (run.status === "running") {
    $("status").textContent = "Running " + names[run.feature] + "…";
    monitoring = setTimeout(() => show(id).catch(report), 1000);
    return;
  }
  if (run.status === "restarted") {
    $("status").textContent = "Restarted";
    const button = document.createElement("button");
    button.textContent = "View replacement run";
    button.onclick = () => show(run.replacement).catch(report);
    box.append(button);
    await load();
    return;
  }
  $("status").textContent = run.error==="CHATGPT_USAGE_LIMIT" ? "Usage paused. Check Manage usage, then reconnect ChatGPT in Settings to resume." :
    run.error==="CHATGPT_USAGE_UNAVAILABLE" ? "ChatGPT usage could not be checked. Try later." :
    run.error==="CHATGPT_ACCOUNT_INELIGIBLE" ? "ChatGPT plan use is unavailable for this account or workspace." :
    run.error==="CHATGPT_UNSUPPORTED_REQUEST" ? "This request uses a capability unavailable on your ChatGPT plan." :
    run.error==="CHATGPT_GRANT_EXPIRED" ? "Reconnect ChatGPT in Settings." :
    run.error==="CHATGPT_RECONNECT_REQUIRED" ? "Reconnect ChatGPT in Settings and check plan access." : run.error || "Complete";
  if (run.status === "complete" && ["imagine", "build"].includes(run.feature)) {
    if (run.feature === "imagine") {
      const el = document.createElement("img");
      el.alt = run.prompt;
      el.src = "/api/runs/" + id + "/image";
      box.append(el);
      const download=document.createElement("a");
      download.href=el.src;download.download="imagine-"+id+".png";download.textContent="Download image";box.append(download);
    }
    const reuse=document.createElement("button");
    reuse.textContent=run.originalBrief ? "Reuse original brief" : "Reuse prompt";
    reuse.onclick=async()=>{
      if($("prompt").value && !await window.satConfirm("Replace the current draft with this prompt?"))return;
      $("feature").value=run.feature;displayFeature();$("prompt").value=run.originalBrief || run.prompt;$("prompt").focus();
    };
    box.append(reuse);
  } else {
    const text = document.createElement("pre");
    text.textContent = run.result || (run.error === "RUNTIME_HTTP_404" && run.runtime === "lightweight"
      ? "The provider could not find this model or endpoint for your account. Check access or choose a different model in Settings. Review any completed tools below before starting another run."
      : run.error?.startsWith("CHATGPT_") ? $("status").textContent : run.error);
    box.append(text);
  }
  if (run.tools?.length) {
    const details = document.createElement("details");
    const summary = document.createElement("summary");
    summary.textContent = "Tool history · " + run.tools.length;
    details.append(summary);
    for (const item of run.tools) {
      const row = document.createElement("p");
      row.textContent = item.tool.replace(/^sat_/, "").replaceAll("_", " ") + " · " + item.status;
      details.append(row);
    }
    box.append(details);
  }
  for (const action of run.actions || []) showAction(box, run, action);
  await load();
  if(run.feature==="chat" && state.runtime==="lightweight" && (memory.learned(run.id) || memory.proposed(run.id)) && displayRequest===version){
    const link=document.createElement("button");
    link.textContent=memory.proposed(run.id)?"Review suggested MEMORY.md edit":"Saved to memory · Review";
    link.onclick=()=>{$("memory-panel").open=true;$("memory-panel").scrollIntoView({block:"center"})};
    box.append(link);
  }
}
$("runtime-form").onsubmit = async (event) => {
  event.preventDefault();
  $("save").disabled = true;
  try {
    await api("/api/runtime", {
      runtime: new FormData(event.target).get("runtime"),
      modelId:$("direct-model").value,
      revision: state.revision,
    });
    if (state.plan) {location.assign("/chat");return;}
    if (location.pathname === "/settings") {
      await load();
      if (state.restartable.length) {
        $("status").textContent =
          runtimeName(state.runtime) +
          " saved. Choose a run to restart, or let it finish.";
        $("restart-title").focus();
        return;
      }
    }
    location.assign(route==="settings" ? "/" : location.pathname);
  } catch (err) {
    report(err);
    await load();
  } finally {
    $("save").disabled = false;
  }
};
let agentRequest;
async function loadAgents(){
  if(route!=="chat")return;
  const data=await api("/api/operations");
  const picker=$("agent-picker");
  for(const row of data.entries.filter(r=>r.kind==="delegation")){
    const model=data.agentModels.find(m=>m.id===row.agentModel);
    const option=new Option(row.name+" · "+(row.agentModel?model?.label||"Model unavailable":"Workspace default"),row.id);
    option.disabled=Boolean(row.agentModel&&!model);
    option.dataset.revision=String(row.revision);
    option.dataset.model=row.agentModel||"";
    picker.add(option);
  }
  picker.onchange=updateActionControl;
  updateActionControl();
}
function updateActionControl() {
  const chat=$("feature").value==="chat";
  const picker=$("agent-picker");
  $("agent-target").hidden=!chat||picker.options.length===1;
  const custom=chat&&picker.value;
  const chosen=picker.selectedOptions[0]?.dataset.model;
  $("agent-hint").textContent=!custom?"":chosen?"This agent replies directly using Lightweight. Each message starts a new brief.":"The delegate and main agent both use your workspace selection.";
  $("plan-badge").hidden=!state?.plan?.connected||Boolean(custom&&chosen&&!chosen.startsWith("chatgpt/"));
  $("active").hidden=Boolean(custom);
  const eligible = chat&&!custom;
  $("memory-panel").hidden=!eligible||state?.runtime!=="lightweight"||!state?.modelId;
  $("action-permission").hidden = !eligible;
  $("project-permission").hidden=!eligible && $("feature").value!=="build";
  if($("project-permission").hidden)$("allow-project").checked=false;
  if (!eligible) $("allow-actions").checked = false;
}

const route = location.pathname.slice(1);
if(route==="chat"&&location.protocol==="http:"&&location.hostname==="127.0.0.1"&&window.top===window){
  $("client-panel").hidden=false;
  $("attach-client").onclick=async()=>{
    const frame=document.createElement("iframe");
    frame.title="Local interactive client";
    frame.setAttribute("sandbox","allow-scripts allow-same-origin");
    frame.src="http://127.0.0.1:3781/";
    frame.className="interactive-frame";
    frame.height="540";
    if($("client-screen").childElementCount && !await window.satConfirm("Opening another panel closes your current session. Continue?"))return;
    $("client-screen").replaceChildren(frame);
    $("client-status").textContent="If Pair does not appear, check Terminal and open the client again.";
  };
}
$("composer-tab").onclick = () => { showHistory = false; showRuns(); };
$("history-tab").onclick = () => { showHistory = true; showRuns(); };
const selected = ["chat","build","imagine","factory"].includes(route) ? route : "chat";
$("feature").value = selected;
const labels = {chat:["Chat","Message","Ask your team to work on a task…"],build:["Build","Brief","Describe the page you want to build…"],imagine:["Imagine","Image description","Describe your image…"],factory:["Run a Factory","Brief","What should your team produce?"]};
function displayFeature(){
  const [title,label,hint]=labels[$("feature").value];
  $("workspace-title").textContent=title;
  document.querySelector("#feature").closest("form").dataset.mode=$("feature").value;
  $("brief-label").textContent=label;
  $("prompt").placeholder=hint;
  updateActionControl();
}
$("feature").onchange=()=>{ $("allow-project").checked=false; displayFeature(); };
displayFeature();
let draftRequest;
$("run-form").onsubmit = async (event) => {
  event.preventDefault();
  $("submit").disabled = true;
  const feature = $("feature").value,
    prompt = $("prompt").value.trim();
  const allowActions =
    !$("action-permission").hidden && $("allow-actions").checked;
  const agent=$("agent-picker").selectedOptions[0];
  if(feature==="chat"&&agent?.value){
    const revision=Number(agent.dataset.revision);
    if(!agentRequest||agentRequest.operation!==agent.value||agentRequest.brief!==prompt||agentRequest.revision!==revision)
      agentRequest={id:crypto.randomUUID(),operation:agent.value,revision,brief:prompt};
    $("agent-picker").disabled=true;
    try{
      const run=await api("/api/operations/run",agentRequest);
      agentRequest=null;
      if($("prompt").value.trim()===prompt)$("prompt").value="";
      await load();
      history.pushState(null,"","/chat?run="+run.id);
      await show(run.id);
    }catch(error){report(error)}
    finally{$("agent-picker").disabled=$("submit").disabled=false}
    return;
  }
  const allowProject=["chat","build"].includes(feature)&&$("allow-project").checked;
  if (
    !draftRequest || allowProject!==draftRequest.allowProject ||
    allowActions !== draftRequest.allowActions ||
    feature !== draftRequest.feature ||
    prompt !== draftRequest.prompt
  )
    draftRequest = { id: crypto.randomUUID(), feature, prompt, allowActions, allowProject, memory:feature==="chat"&&state.runtime==="lightweight"?memory.consent():undefined };
  try {
    const run = await api("/api/runs", draftRequest);
    draftRequest = null;
    $("allow-project").checked=false;
    $("allow-actions").checked = false;
    $("prompt").value = "";
    await load();
    history.pushState(null,"",location.pathname+"?run="+run.id);
    await show(run.id);
  } catch (err) {
    report(err);
  } finally {
    $("submit").disabled = false;
  }
};
load()
  .then(loadAgents)
  .then(() => {
    const id = new URLSearchParams(location.search).get("run");
    if (id && /^[a-f0-9-]{36}$/i.test(id) && !["dashboard","settings"].includes(route))
      return show(id);
  })
  .catch(report);

window.addEventListener("popstate", () => {
 const id=new URLSearchParams(location.search).get("run");
 if(id && /^[a-f0-9-]{36}$/i.test(id)) show(id).catch(report);
 else { ++displayRequest; clearTimeout(monitoring); $("detail").replaceChildren(); $("status").textContent=""; }
});

let opened=null,editingFile=false,fileEpoch=0;
const fileError=e=>{$("file-status").textContent=e.message};
async function browseFiles(){
 const files=await api("/api/project");
 $("file-select").replaceChildren(new Option("New file",""),...files.map(f=>new Option(f.path,f.path)));
 $("file-select").value=opened?.path||"";
}
function openFile(file){
 opened=file;editingFile=false;
 $("file-path").value=file?.path||"";
 $("file-path").disabled=!!file;
 $("file-content").value=file?.text||"";
 $("file-remove").disabled=!file;
}
openFile(null);
$("project-browser").ontoggle=()=>{if($("project-browser").open)browseFiles().catch(fileError)};
for(const id of ["file-path","file-content"])$(id).oninput=()=>{editingFile=true;fileEpoch++};
$("file-select").onchange=async()=>{
 const name=$("file-select").value;
 if(editingFile&&!await window.satConfirm("Discard local file edits?")){$("file-select").value=opened?.path||"";return}
 const epoch=++fileEpoch;
 try{
  const file=name?await api("/api/project/file?path="+encodeURIComponent(name)):null;
  if(epoch===fileEpoch){openFile(file);$("file-status").textContent=""}
 }catch(e){fileError(e)}
};
for(const op of ["save","remove"])$("file-"+op).onclick=async()=>{
 const path=$("file-path").value,text=op==="save"?$("file-content").value:"";
 if(op==="remove"&&!await window.satConfirm("Delete "+path+"?"))return;
 const epoch=++fileEpoch;
 try{
  const result=await api("/api/project/"+(op==="save"?"save":"delete"),{path,text,revision:opened?.revision||0});
  if(epoch===fileEpoch){openFile(op==="save"?{...result,text}:null);await browseFiles();$("file-status").textContent=op==="save"?"Saved":"Removed"}
 }catch(e){fileError(e)}
};
