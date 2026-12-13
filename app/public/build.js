// Keep unsaved drafts attached to their version while comparing pages.
const drafts = new Map();
let narrow = false;
const node = (tag, text) => {
  const el = document.createElement(tag);
  if (text) el.textContent = text;
  return el;
};

export function showBuild(box, run, state, api, navigate, report) {
  const version = run.operation?.version || 1;
  const toolbar = node("div");
  toolbar.className = "build-toolbar";
  const versions = node("select");
  versions.setAttribute("aria-label", "Version history");
  for (const entry of run.versions) {
    const from = entry.baseVersion ? " from v" + entry.baseVersion : " · Original";
    const status = entry.status === "complete" ? "" : " · " + entry.status;
    versions.add(new Option("v" + entry.version + from + status + " · " + entry.brief, entry.id));
  }
  versions.value = run.id;
  versions.onchange = () => navigate(versions.value);
  toolbar.append(versions);
  box.append(toolbar);
  if (run.status !== "complete") return;

  const frame = node("iframe");
  frame.setAttribute("sandbox", "");
  frame.title = "Build preview";
  frame.src = "/api/runs/" + run.id + "/preview";
  const size = node("button");
  function updateSize() {
    size.textContent = narrow ? "Full width" : "Phone width";
    frame.classList.toggle("build-narrow", narrow);
  }
  updateSize();
  size.onclick = () => { narrow = !narrow; updateSize(); };
  toolbar.append(size);
  box.append(frame);

  const draft = drafts.get(run.id) || {};
  function editor(local) {
    const form = node("form");
    const input = node("textarea");
    const key = local ? "source" : "changes";
    const label = node("label", local ? "HTML source" : "What should change in v" + version + "?");
    input.required = true;
    input.rows = local ? 14 : 2;
    input.maxLength = local ? 200000 : 6000;
    input.value = draft[key] ?? (local ? run.result : "");
    input.id = "build-" + key;
    label.htmlFor = input.id;
    if (!local) input.placeholder = "Keep the layout and add a pricing section…";
    const note = node("small", local
      ? "Save a new version locally without using a model. Review the source before running it outside the sandbox."
      : "Sends this saved page and your changes to " + state.modelId + ". Your original stays in history.");
    const submit = node("button", local ? "Save new version" : "Revise with AI");
    submit.type = "submit";
    submit.disabled = !draft[key];
    const status = node("span");
    status.setAttribute("role", "status");
    input.oninput = () => {
      draft[key] = input.value;
      drafts.set(run.id, draft);
      delete draft[key + "Id"];
      submit.disabled = !input.value.trim();
      status.textContent = "";
    };
    form.append(label, input, note, submit, status);
    form.onsubmit = async (event) => {
      event.preventDefault();
      if (!input.value.trim()) return;
      input.readOnly = submit.disabled = true;
      const id = draft[key + "Id"] ||= crypto.randomUUID();
      try {
        const result = await api(local ? "/api/build/source" : "/api/runs", {
          id, buildBase: run.id,
          ...(local ? { source: input.value } : {
            feature: "build", prompt: input.value.trim(), settingsRevision: state.revision,
          }),
        });
        if (draft[key + "Id"] === id) {
          delete draft[key];
          delete draft[key + "Id"];
          if (!Object.keys(draft).length) drafts.delete(run.id);
        }
        if (form.isConnected) navigate(result.id);
      } catch (error) {
        status.textContent = error.message;
        input.readOnly = submit.disabled = false;
        report(error);
      }
    };
    return form;
  }

  if (state.runtime === "lightweight" && state.modelId) box.append(editor(false));
  const details = node("details");
  details.open = draft.source !== undefined;
  const download = node("a", "Download source (.html.txt)");
  download.href = "/api/runs/" + run.id + "/source";
  download.download = "build-v" + version + ".html.txt";
  details.append(node("summary", "Page source"), download, editor(true));
  box.append(details);
}
