// Only the authenticated editor renders controls and handles events. The
// preview frame has no script, form submission or messaging capabilities.
const drafts = new Map();
function node(tag, text) {
  const el = document.createElement(tag);
  if (text !== undefined) el.textContent = text;
  return el;
}
function button(text, handler) {
  const el = node("button", text);
  el.type = "button";
  el.onclick = handler;
  return el;
}

export function showRecords(box, run, api) {
  const schema = run.form;
  if (!schema) return;
  if (schema.error) {
    box.append(node("p", "Fix the SAT_FORM declaration in Page source to enable private records."));
    return;
  }
  const section = node("section");
  section.className = "build-records";
  section.setAttribute("aria-label", "Private form");
  const heading = node("h2", schema.title);
  const note = node("small", "Owner only · Use sample data. Entries are saved in this workspace and shared across versions. Keep sensitive information out.");
  const status = node("p");
  status.setAttribute("role", "status");
  section.append(heading, note);
  if (schema.inherited) section.append(node("p",
    "This version keeps the original fields and records. Start a separate Build to change the fields."));
  const form = node("form");
  form.autocomplete = "off";
  const rows = node("div");
  const controls = node("div");
  const listTitle = node("h3", "Saved records");
  const reload = button("Refresh", () => load());
  controls.append(listTitle, reload);
  section.append(form, status, controls, rows);
  box.append(section);

  const inputs = schema.fields.map(field => {
    const label = node("label", field.label + (field.required ? "" : " (optional)"));
    const input = node(field.type === "textarea" ? "textarea" : "input");
    if (field.type !== "textarea") input.type = field.type;
    if (field.type === "number") input.step = "any";
    input.maxLength = 500;
    input.required = field.required;
    label.append(input);
    form.append(label);
    return input;
  });
  const submit = node("button");
  submit.type = "submit";
  const cancel = button("Clear", () => {
    reset();
    status.textContent = "";
  });
  form.append(submit, cancel);
  let draft;
  function reset(existing) {
    draft = existing || { id:crypto.randomUUID(), revision:0, values:[] };
    inputs.forEach((input, index) => { input.value = draft.values[index] || ""; });
    submit.textContent = draft.revision ? "Save changes" : "Add record";
    cancel.textContent = draft.revision ? "Cancel edit" : "Clear";
    if (existing) drafts.set(schema.collection, draft);
    else drafts.delete(schema.collection);
  }
  reset(drafts.get(schema.collection));
  form.oninput = () => {
    draft.values = inputs.map(input => input.value);
    drafts.set(schema.collection, draft);
  };

  let epoch = 0, saving = false;
  async function load(before) {
    const request = ++epoch;
    try {
      const result = await api("/api/build/records?build=" + run.id + (before ? "&before=" + before : ""));
      if (request !== epoch || !section.isConnected) return;
      if (!before) rows.replaceChildren();
      rows.querySelector(".older-records")?.remove();
      if (!result.records.length && !before) rows.append(node("p", "No records yet."));
      for (const record of result.records) {
        const item = node("div");
        const values = node("dl");
        schema.fields.forEach((field,index) => {
          values.append(node("dt", field.label), node("dd", record.values[index] || "—"));
        });
        const edit = button("Edit", async () => {
          if (saving || (drafts.has(schema.collection) && !await window.satConfirm("Discard the current form draft?"))) return;
          reset({...record});
          status.textContent = "";
          inputs[0].focus();
        });
        const remove = button("Delete", async () => {
          if (saving || !await window.satConfirm("Delete this record from all versions of this Build?")) return;
          await write(record, null);
        });
        item.append(values, node("small", "Updated " + new Date(record.updated).toLocaleString()), edit, remove);
        rows.append(item);
      }
      if (result.next) {
        const more = button("Load older records", () => load(result.next));
        more.className = "older-records action";
        rows.append(more);
      }
    } catch (error) {
      if (request === epoch) status.textContent = "Could not refresh records. " + error.message;
    }
  }
  async function write({id, revision}, values) {
    if (saving || !section.isConnected) return;
    saving = true;
    form.inert = true;
    rows.inert = true;
    status.textContent = "Saving…";
    try {
      await api("/api/build/records", {build:run.id, id, revision, values});
      if (draft.id === id && (section.isConnected || drafts.get(schema.collection) === draft)) reset();
      status.textContent = values ? "Record saved." : "Record deleted.";
      await load();
    } catch (error) {
      status.textContent = error.message === "record changed"
        ? "This record changed. Refresh and review it before editing again."
        : "Could not save. " + error.message;
    } finally {
      saving = false;
      form.inert = false;
      rows.inert = false;
    }
  }
  form.onsubmit = event => {
    event.preventDefault();
    void write(draft, inputs.map(input => input.value));
  };
  void load();
}
