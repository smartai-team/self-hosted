const $ = (id) => document.getElementById(id);
let state;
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
  lightweight: "Runs directly with your AI key.",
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
async function load() {
  state = await api("/api/workspace");
  listRestarts();
  const setup = !state.runtime || location.pathname === "/settings";
  $("setup").hidden = !setup;
  $("workspace").hidden = setup;
  if (setup) {
    $("setup-title").textContent = state.runtime
      ? "Runtime settings"
      : "Choose your runtime";
    const choices = $("choices");
    choices.querySelectorAll("label").forEach((e) => e.remove());
    for (const option of state.options) {
      const label = document.createElement("label");
      const input = document.createElement("input");
      input.type = "radio";
      input.name = "runtime";
      input.value = option.id;
      input.required = true;
      input.disabled = !option.configured;
      input.checked = option.id === state.runtime;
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
    return;
  }
  updateActionControl();
  $("active").textContent = runtimeName(state.runtime);
  $("runs").replaceChildren();
  for (const run of state.runs) {
    const button = document.createElement("button");
    button.textContent =
      names[run.feature] +
      " · " +
      (run.feature === "imagine"
        ? "Image provider"
        : runtimeName(run.runtime)) +
      " · " +
      run.status +
      " · " +
      run.prompt;
    button.onclick = () => show(run.id).catch(report);
    $("runs").append(button);
  }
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
  $("status").textContent = run.error || "Complete";
  if (run.status === "complete" && ["imagine", "build"].includes(run.feature)) {
    const el = document.createElement(
      run.feature === "build" ? "iframe" : "img",
    );
    if (run.feature === "build") {
      el.setAttribute("sandbox", "");
      el.title = "Build preview";
    } else el.alt = run.prompt;
    el.src =
      "/api/runs/" + id + (run.feature === "build" ? "/preview" : "/image");
    box.append(el);
  } else {
    const text = document.createElement("pre");
    text.textContent = run.result || run.error;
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
}
$("runtime-form").onsubmit = async (event) => {
  event.preventDefault();
  $("save").disabled = true;
  try {
    await api("/api/runtime", {
      runtime: new FormData(event.target).get("runtime"),
      revision: state.revision,
    });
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
    location.assign("/");
  } catch (err) {
    report(err);
    await load();
  } finally {
    $("save").disabled = false;
  }
};
function updateActionControl() {
  const eligible =
    $("feature").value === "chat";
  $("action-permission").hidden = !eligible;
  if (!eligible) $("allow-actions").checked = false;
}
$("feature").onchange = updateActionControl;
let draftRequest;
$("run-form").onsubmit = async (event) => {
  event.preventDefault();
  $("submit").disabled = true;
  const feature = $("feature").value,
    prompt = $("prompt").value.trim();
  const allowActions =
    !$("action-permission").hidden && $("allow-actions").checked;
  if (
    !draftRequest ||
    allowActions !== draftRequest.allowActions ||
    feature !== draftRequest.feature ||
    prompt !== draftRequest.prompt
  )
    draftRequest = { id: crypto.randomUUID(), feature, prompt, allowActions };
  try {
    const run = await api("/api/runs", draftRequest);
    draftRequest = null;
    $("allow-actions").checked = false;
    $("prompt").value = "";
    await load();
    await show(run.id);
  } catch (err) {
    report(err);
  } finally {
    $("submit").disabled = false;
  }
};
load()
  .then(() => {
    const id = new URLSearchParams(location.search).get("run");
    if (id && /^[a-f0-9-]{36}$/i.test(id) && location.pathname === "/")
      return show(id);
  })
  .catch(report);
