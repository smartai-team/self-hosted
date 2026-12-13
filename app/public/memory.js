export function setupMemory(api) {
  const $ = (id) => document.getElementById("memory-" + id);
  let state,
    epoch = 0,
    busy = false;
  const status = (message) => {
    $("status").textContent = message;
  };
  function render(next) {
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
    $("clear").disabled = state.entries.length === 0;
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
      render(next);
      status(message);
      return true;
    } catch (err) {
      $("mode").value = state.mode;
      status(err.message + ". Refresh before retrying.");
      return false;
    } finally {
      busy = false;
      $("body").disabled = false;
    }
  }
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
        "Forget all saved memories for this model and reset chat context? Previous runs stay visible.",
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
    learned: (id) => state?.entries.some((entry) => entry.source === id),
    consent: () =>
      state ? { model: state.model, revision: state.revision } : undefined,
  };
}
