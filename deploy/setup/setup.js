"use strict";
const el = id => document.getElementById(id);
const token = location.hash.slice(1);
history.replaceState(null, "", "/");
const password = el("password"), key = el("key"), form = el("install");
const messages = {
  key: "OpenAI didn’t recognize this API key. Check it and try again.",
  access: "This key needs access to read the GPT-4.1 mini model. Check its permissions in OpenAI.",
  limit: "OpenAI is limiting requests. Wait a minute and try again.",
  network: "Couldn’t reach OpenAI. Check your internet connection and try again.",
};
function screen(title, intro) {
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
    const {state} = await response.json();
    if (state === "ready") {
      screen("Your workspace is ready", "Lightweight is set up with GPT-4.1 mini.");
      el("finish").hidden = false;
    } else if (state === "failed") {
      screen("Docker needs attention", "Your settings are saved. Make sure Docker is running and has enough disk space. Retry with the same settings.");
      el("retry").hidden = false;
    } else if (state === "starting") {
      if (el("progress").hidden) {
        screen("Starting your workspace", "Your key passed the model access check. Docker is preparing the workspace and runtimes.");
        el("progress").hidden = false;
        el("status").textContent = "The first download can take several minutes. Keep Terminal open.";
      }
      setTimeout(status, 2500);
    } else {
      el("retry").hidden = form.hidden = false;
      el("submit").disabled = false;
    }
  } catch {
    screen("Connection interrupted", "Reopen the private setup link from Terminal to check the installation. Your settings may already be saved.");
  }
}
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
  if (!/^sk-[a-zA-Z0-9_-]{16,480}$/.test(key.value.trim())) {
    key.focus();
    error.textContent = "Paste the full OpenAI API key, starting with sk-.";
    return;
  }
  el("submit").disabled = true;
  el("submit").textContent = "Checking model access…";
  password.readOnly = key.readOnly = true;
  try {
    const response = await post("/install", {password:password.value, key:key.value.trim()});
    if (response.status === 403) return expired();
    if (response.status === 409) return screen("Settings already exist", "Your existing settings were preserved. Open the workspace from your original installation.");
    if (response.ok) {
      password.value = key.value = "";
      return status();
    }
    error.textContent = response.status === 422 ? messages[(await response.json()).error]
      : response.status === 400 ? "Check the password and API key for unsupported characters."
      : "Couldn’t save settings. Check write permissions for the installation folder.";
  } catch {
    return status();
  } finally {
    password.readOnly = key.readOnly = false;
    el("submit").disabled = false;
    el("submit").textContent = "Test connection and start";
  }
};
el("submit").disabled = true;
if (!token) expired();
else status();
