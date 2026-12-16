"use strict";
const el = id => document.getElementById(id);
const token = location.hash.slice(1);
history.replaceState(null, "", "/");
const password = el("password"), key = el("key"), form = el("install");
const os = matchMedia("(prefers-color-scheme: dark)");
const radios = [...document.querySelectorAll('[name="theme"]')];
const preference = "sat.setup.appearance";
let mode = "system";
try {
  const saved = localStorage.getItem(preference);
  if (radios.some(radio => radio.value === saved)) mode = saved;
} catch { /* Setup also works without browser storage. */ }
function applyTheme() {
  const color = mode === "system" ? (os.matches ? "dark" : "light") : mode;
  document.documentElement.dataset.theme = color;
  el("chat").hash = "sat-theme=" + mode;
}
for (const radio of radios) {
  radio.checked = radio.value === mode;
  radio.onchange = () => {
    mode = radio.value;
    try { localStorage.setItem(preference, mode); } catch { /* Keep this choice in memory. */ }
    applyTheme();
  };
}
os.addEventListener("change", applyTheme);
applyTheme();

const provider = el("provider"), model = el("model");
const messages = {
  key: "This key wasn’t recognized. Check the provider and paste the full API key.",
  access: "This key can’t see the selected model. Check API permissions or choose another model.",
  limit: "Your provider is limiting requests. Wait a minute and try again.",
  network: "Couldn’t verify the connection. Check your internet connection and try again.",
};
const secondary=()=>el("secondary").querySelectorAll("input");
function clearKeys(){
  password.value=key.value="";
  for(const input of secondary())input.value="";
}
function configureProviders(items) {
  if (provider.options.length) return;
  for(const {id,name} of items){
    const row=document.createElement("label"),input=document.createElement("input");
    input.type="password";input.autocomplete="off";input.maxLength=480;
    input.dataset.provider=id;input.placeholder="Optional API key";
    row.append(name,input);
    el("secondary").append(row);
  }
  items = [...items];
  items.splice(1,0,{id:"chatgpt",name:"ChatGPT plan",models:["chatgpt/plan"]});
  provider.replaceChildren(...items.map(item => new Option(item.name, item.id)));
  provider.onchange = () => {
    // Never reuse a key after switching the destination.
    key.value = "";
    el("error").textContent = "";
    const item = items[provider.selectedIndex];
    for(const input of secondary()){
      input.disabled=input.dataset.provider===item.id;
      input.parentElement.hidden=input.disabled;
      if(input.disabled)input.value="";
    }
    model.replaceChildren(...item.models.map(id => new Option(id.slice(item.id.length + 1), id)));
    const plan = item.id === "chatgpt";
    el("key-fields").hidden = plan;
    key.disabled = plan;
    el("submit").textContent = plan ? "Start workspace" : "Test connection and start";
    if(plan) {
      model.options[0].text = "Choose after sign-in";
      model.disabled = true;
      el("runtime-note").textContent = "Sign in once for Lightweight, OpenClaw and Hermes. Eligible requests use your ChatGPT plan or credits.";
      return;
    }
    model.disabled = false;
    el("get-key").href = item.keys;
    el("get-key").hidden = false;
    el("runtime-note").textContent = "Starts on Lightweight. Switch to OpenClaw or Hermes in Settings.";
    el("key-note").textContent = item.id === "openrouter"
      ? "We check your OpenRouter key without sending a prompt. Model access and credit are checked on your first chat."
      : "We check model access with " + item.name.split(" · ")[0] + " without sending a prompt. Chat requires API permission and credit.";
    key.placeholder = "Paste your " + item.name.split(" · ")[0] + " key";
  };
  provider.onchange();
}
function screen(title, intro) {
  el("companion").hidden = true;
  el("retry").hidden = form.hidden = el("progress").hidden = el("finish").hidden = true;
  el("title").textContent = title;
  el("intro").textContent = intro;
  el("title").focus();
}
function expired() {
  screen("Open your private link", "Use the setup link in Terminal. If it expired, restart setup from your installation folder.");
}
async function post(path, body = {}) {
  return fetch(path, {
    method:"POST", headers:{"Content-Type":"application/json", "X-Setup":token},
    body:JSON.stringify(body), signal:AbortSignal.timeout(20000), redirect:"error",
  });
}
async function status() {
  try {
    const response = await post("/status");
    if (!response.ok) return expired();
    const {state, providers, model: chosen, claude} = await response.json();
    el("open-claude").hidden = !claude;
    el("install-claude").hidden = !!claude;
    if (state === "ready") {
      el("in-chat").hidden=!claude;
      screen("Your workspace is ready", chosen === "chatgpt/plan" ? "Open Chat to sign in with ChatGPT and choose your model." : "Lightweight is set up with " + chosen + ".");
      el("finish").hidden = el("companion").hidden = false;
    } else if (state === "failed") {
      screen("Docker needs attention", "Your settings are saved. Make sure Docker is running and has enough disk space. Retry with the same settings.");
      el("retry").hidden = false;
    } else if (state === "starting") {
      if (el("progress").hidden) {
        screen("Starting your workspace", "Docker is preparing the workspace and runtimes.");
        el("progress").hidden = false;
        el("status").textContent = "The first download can take several minutes. Keep Terminal open.";
      }
      setTimeout(status, 2500);
    } else {
      el("retry").hidden = true;
      configureProviders(providers);
      form.hidden = el("companion").hidden = false;
      el("submit").disabled = false;
    }
  } catch {
    screen("Connection interrupted", "Reopen the private setup link from Terminal to check the installation. Your settings may already be saved.");
  }
}
el("in-chat").onclick = async () => {
  el("in-chat").disabled = el("open-claude").disabled = true;
  try {
    const r=await post("/interactive");
    if(r.status!==202)throw Error();
    screen("Pair your session", "Open Chat, choose Interactive client and pair with the Terminal window. This runs with your local permissions.");
    el("finish").hidden=false;
  } catch {
    screen("Check Terminal", "Run python3 -I deploy/setup.py --claude-chat to start the local session.");
  }
};
el("open-claude").onclick = async () => {
  if(el("open-claude").disabled)return;
  el("open-claude").disabled = el("submit").disabled = true;
  const ready = !el("finish").hidden;
  clearKeys();
  try {
    const response = await post("/claude");
    if(response.status !== 202)throw Error();
    screen("Continue in Terminal", "Sign in and work directly in Claude Code. SAT can read files you save in the workspace folder.");
  } catch {
    screen("Check Terminal", "If Claude Code did not open, run python3 -I deploy/setup.py --claude in the installation folder.");
  }
  if(ready)el("finish").hidden = false;
};
el("retry").onclick = async () => {
  el("retry").disabled = true;
  try { await post("/retry"); }
  catch { /* Check the status before suggesting another attempt. */ }
  finally { el("retry").disabled = false; }
  await status();
};
el("reveal").onclick = () => {
  password.type = password.type === "password" ? "text" : "password";
  el("reveal").setAttribute("aria-label", password.type === "password" ? "Show password" : "Hide password");
  el("reveal").textContent = password.type === "password" ? "Show" : "Hide";
};
form.onsubmit = async event => {
  event.preventDefault();
  const error = el("error");
  error.textContent = "";
  if (el("submit").disabled) return;
  if ([...password.value].length < 12 || password.value.trim() !== password.value) {
    password.focus();
    error.textContent = "Use at least 12 characters with no spaces at either end.";
    return;
  }
  if (!key.disabled && !/^[a-zA-Z0-9_.-]{16,480}$/.test(key.value.trim())) {
    key.focus();
    error.textContent = "Paste the full API key for the selected provider.";
    return;
  }
  el("open-claude").disabled = true;
  el("submit").disabled = true;
  el("submit").textContent = key.disabled ? "Starting…" : "Checking connection…";
  provider.disabled = model.disabled = true;
  password.readOnly = key.readOnly = true;
  const extra={};
  for(const input of secondary()){
    input.readOnly=true;
    if(!input.disabled&&input.value.trim())extra[input.dataset.provider]=input.value.trim();
  }
  try {
    const response = await post("/install", {password:password.value, key:key.disabled ? "" : key.value.trim(), model:model.value,extra});
    if (response.status === 403) return expired();
    if (response.status === 409) return screen("Settings already exist", "Your existing settings were preserved. Open the workspace from your original installation.");
    if (response.ok) {
      clearKeys();
      return status();
    }
    const failure=response.status===422 ? await response.json() : null;
    error.textContent = failure ? (failure.provider?failure.provider+" · ":"")+messages[failure.error]
      : response.status === 400 ? "Check the selected provider, API key and password."
      : "Couldn’t save settings. Check write permissions for the installation folder.";
  } catch {
    return status();
  } finally {
    provider.disabled = false;
    model.disabled = key.disabled;
    password.readOnly = key.readOnly = false;
    for(const input of secondary())input.readOnly=false;
    el("open-claude").disabled = el("submit").disabled = false;
    el("submit").textContent = key.disabled ? "Start workspace" : "Test connection and start";
  }
};
el("submit").disabled = true;
if (!token) expired();
else status();
