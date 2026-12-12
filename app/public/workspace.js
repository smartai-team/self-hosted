const $ = (id) => document.getElementById(id);
let state;
let monitoring;
let displayRequest = 0;
const names = {
  chat: "Chat",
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
async function load() {
  state = await api("/api/workspace");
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
    location.assign("/");
  } catch (err) {
    report(err);
    await load();
  } finally {
    $("save").disabled = false;
  }
};
let draftRequest;
$("run-form").onsubmit = async (event) => {
  event.preventDefault();
  $("submit").disabled = true;
  const feature = $("feature").value,
    prompt = $("prompt").value.trim();
  if (
    !draftRequest ||
    feature !== draftRequest.feature ||
    prompt !== draftRequest.prompt
  )
    draftRequest = { id: crypto.randomUUID(), feature, prompt };
  try {
    const run = await api("/api/runs", draftRequest);
    draftRequest = null;
    $("prompt").value = "";
    await load();
    await show(run.id);
  } catch (err) {
    report(err);
  } finally {
    $("submit").disabled = false;
  }
};
load().catch(report);
