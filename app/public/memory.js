export function setupMemory(api) {
  const $ = (id) => document.getElementById("memory-" + id);
  let state,
    epoch = 0,
    busy = false;
  const status = (message) => {
    $("status").textContent = message;
  };
  let base;
  const dirty = () => $("markdown").value !== base;
  function render(next, resetDraft = false) {
    const before = state;
    state = next;
    $("panel").hidden = !state;
    if (!state) return;
    $("title").textContent =
      "Chat memory · " +
      { off: "Off", auto: "Automatic", manual: "Manual" }[state.mode] +
      (state.entries.length ? " · " + state.entries.length : "");
    $("model").textContent = state.model;
    $("mode").value = state.mode;
    const doc = state.document;
    const active = doc.enabled && state.mode !== "off";
    $("clear").disabled =
      !state.entries.length && !doc.markdown && !doc.proposal;
    $("title").textContent +=
      (active ? " · MEMORY.md" : "") + (doc.proposal ? " · Review edit" : "");
    $("enabled").checked = doc.enabled;
    $("suggest").disabled = !active || !!doc.proposal;
    if (
      $("suggest").disabled ||
      before?.revision !== state.revision ||
      before?.model !== state.model
    )
      $("suggest").checked = false;
    $("review").hidden = !doc.proposal;
    $("diff").textContent = "";
    if (doc.proposal) {
      const { line, replacement, source } = doc.proposal;
      $("origin").href = "/chat?run=" + encodeURIComponent(source);
      $("diff").textContent =
        (line ? "− " + doc.markdown.split("\n")[line - 1] + "\n" : "") +
        (replacement ? "+ " + replacement : "Remove this line");
    }
    $("download").disabled = !doc.markdown;
    if (resetDraft || before?.model !== state.model || !dirty()) {
      base = doc.markdown;
      $("markdown").value = base;
    } else if (base !== doc.markdown)
      status(
        "MEMORY.md changed. Copy your draft before reloading the saved document.",
      );
    $("write").disabled = base !== doc.markdown;
    if (before?.model !== state.model) {
      $("note").value = "";
      status("");
    }
    if (before?.model === state.model && before.revision === state.revision)
      return;
    $("list").replaceChildren();
    for (const entry of state.entries) {
      const li = document.createElement("li"),
        note = document.createElement("span"),
        source = document.createElement("small");
      const content = document.createElement("span");
      content.textContent = entry.text;
      note.append(content);
      if (entry.source === "owner") source.textContent = "Added by you";
      else {
        const link = document.createElement("a");
        link.href = "/chat?run=" + encodeURIComponent(entry.source);
        link.textContent = "From chat";
        source.append(link);
      }
      note.append(source);
      const edit = document.createElement("button"),
        remove = document.createElement("button");
      edit.textContent = "Edit";
      remove.textContent = "Forget";
      edit.onclick = () => {
        const form = document.createElement("form"),
          input = document.createElement("input"),
          save = document.createElement("button"),
          cancel = document.createElement("button");
        input.setAttribute("aria-label", "Edit memory");
        input.required = true;
        input.maxLength = 200;
        input.value = entry.text;
        save.type = "submit";
        save.textContent = "Save";
        cancel.type = "button";
        cancel.textContent = "Cancel";
        cancel.onclick = () => li.replaceChildren(note, edit, remove);
        form.onsubmit = async (e) => {
          e.preventDefault();
          await change(
            { action: "save", id: entry.id, text: input.value },
            "Updated and started fresh chat context.",
          );
        };
        form.append(input, save, cancel);
        li.replaceChildren(form);
        input.focus();
      };
      remove.onclick = async () => {
        if (
          await window.satConfirm(
            "Forget this memory and start fresh chat context? Previous runs stay visible.",
          )
        )
          await change(
            { action: "forget", id: entry.id },
            "Forgot this memory.",
          );
      };
      li.append(note, edit, remove);
      $("list").append(li);
    }
  }
  async function refresh() {
    const ticket = ++epoch;
    const next = await api("/api/chat/memory");
    if (ticket === epoch) render(next);
  }
  async function change(change, message) {
    if (!state || busy) return false;
    busy = true;
    ++epoch;
    $("body").disabled = true;
    try {
      const next = await api("/api/chat/memory", {
        model: state.model,
        revision: state.revision,
        change,
      });
      ++epoch;
      render(
        next,
        ["clear", "document"].includes(change.action) || change.accept === true,
      );
      status(message);
      return true;
    } catch (err) {
      $("mode").value = state.mode;
      $("enabled").checked = state.document.enabled;
      status(err.message + ". Refresh before retrying.");
      return false;
    } finally {
      busy = false;
      $("body").disabled = false;
    }
  }
  $("enabled").onchange = () =>
    change(
      { action: "enableDocument", enabled: $("enabled").checked },
      "Updated MEMORY.md access. Recent context reset.",
    );
  $("write").onclick = async () => {
    const markdown = $("markdown").value;
    if (
      state.document.markdown &&
      !markdown.trim() &&
      !(await window.satConfirm("Remove the private MEMORY.md copy?"))
    )
      return;
    await change(
      { action: "document", markdown: markdown.trim() ? markdown : "" },
      "Saved MEMORY.md locally. Recent context reset.",
    );
  };
  $("accept").onclick = async () => {
    if (dirty())
      return status("Save or reload your draft before applying an edit.");
    await change(
      { action: "reviewDocument", accept: true },
      "Applied edit. Recent context reset.",
    );
  };
  $("reject").onclick = () =>
    change(
      { action: "reviewDocument", accept: false },
      "Suggestion dismissed. Recent context reset.",
    );
  $("revert").onclick = async () => {
    if (dirty() && !(await window.satConfirm("Discard your MEMORY.md draft?")))
      return;
    try {
      await refresh();
      if (state) render(state, true);
      status("Reloaded saved document.");
    } catch (err) {
      status(err.message);
    }
  };
  $("download").onclick = () => {
    const link = document.createElement("a");
    link.download = "MEMORY.md";
    link.href = URL.createObjectURL(
      new Blob([state.document.markdown], { type: "text/markdown" }),
    );
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  };
  $("import").onclick = async () => {
    if (
      busy ||
      !(await window.satConfirm(
        "Load the mounted MEMORY.md into this editor? This replaces any unsaved draft. Review it before saving.",
      ))
    )
      return;
    const ticket = ++epoch;
    busy = true;
    $("body").disabled = true;
    try {
      const { markdown } = await api("/api/chat/memory", {
        model: state.model,
        revision: state.revision,
        change: { action: "previewMount" },
      });
      if (ticket !== epoch) return;
      $("markdown").value = markdown;
      status("Preview only. Check for sensitive details before saving.");
    } catch (err) {
      status(err.message);
    } finally {
      busy = false;
      $("body").disabled = false;
    }
  };
  $("mode").onchange = () =>
    change(
      { action: "mode", mode: $("mode").value },
      "Updated. New chats start with fresh context.",
    );
  $("form").onsubmit = async (event) => {
    event.preventDefault();
    if (
      await change(
        { action: "save", text: $("note").value },
        state.mode === "off"
          ? "Saved locally. Choose Manual or Automatic to use it."
          : "Saved for future chats.",
      )
    )
      $("note").value = "";
  };
  $("clear").onclick = async () => {
    if (
      await window.satConfirm(
        "Forget all preferences, the private MEMORY.md copy, draft and suggestions for this model and reset chat context? Previous runs stay visible.",
      )
    )
      await change({ action: "clear" }, "All memories forgotten.");
  };
  $("reset").onclick = async () => {
    if (
      await window.satConfirm(
        "Start fresh chat context? Saved memories and previous runs will remain.",
      )
    )
      await change(
        { action: "reset" },
        "Previous turns will no longer be included.",
      );
  };
  return {
    refresh,
    proposed: (id) => state?.document.proposal?.source === id,
    learned: (id) => state?.entries.some((entry) => entry.source === id),
    consent: () => {
      if (!state) return;
      const suggest = $("suggest").checked;
      $("suggest").checked = false;
      return { model: state.model, revision: state.revision, suggest };
    },
  };
}
