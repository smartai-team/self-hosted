const $ = (id) => document.getElementById(id);
let editing;
let newEntryID = crypto.randomUUID();
async function api(action, payload) {
  const res = await fetch(
    "/api/operations" + (action ? "/" + action : ""),
    payload && {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
    },
  );
  const body = await res.json();
  if (!res.ok) throw Error(body.error);
  return body;
}
function report(error) {
  $("status").textContent = error.message;
}
function configure() {
  const kind = $("kind").value;
  $("body-title").textContent = ["workflow", "factory"].includes(kind)
    ? "Steps, one per line: name | agent role | instructions"
    : kind === "task"
      ? "Description"
      : kind === "artifact"
        ? "Text"
        : "Instructions";
  $("slug-title").textContent =
    kind === "skill"
      ? "Skill directory under workspace/skills"
      : kind === "connector"
        ? "Configured connector name"
        : "Delegate role";
  $("slug-label").hidden = !["skill", "delegation", "connector"].includes(kind);
  $("body-label").hidden = ["skill", "connector"].includes(kind);
  $("state-label").hidden = kind !== "task";
  $("publish-label").hidden = kind !== "artifact";
}
function reset() {
  editing = undefined;
  newEntryID = crypto.randomUUID();
  $("editor").reset();
  $("kind").disabled = false;
  $("cancel").hidden = true;
  configure();
}
$("kind").onchange = configure;
$("cancel").onclick = reset;
function value() {
  const kind = $("kind").value,
    name = $("name").value,
    body = $("body").value;
  if (["workflow", "factory"].includes(kind)) {
    const steps = body
      .trim()
      .split("\n")
      .map((line) => {
        const [name, agent, ...instructions] = line.split("|");
        if (!agent || !instructions.length)
          throw Error("Each step needs a name, agent role and instructions.");
        return {
          name: name.trim(),
          agent: agent.trim(),
          instructions: instructions.join("|").trim(),
        };
      });
    return { kind, name, steps };
  }
  if (kind === "connector") return { kind, name, connector: $("slug").value };
  if (kind === "skill") return { kind, name, skill: $("slug").value };
  if (kind === "delegation")
    return { kind, name, agent: $("slug").value, instructions: body };
  if (kind === "pulse") return { kind, name, instructions: body };
  if (kind === "artifact")
    return { kind, name, body, published: $("published").checked };
  return { kind, name, body, status: $("task-state").value };
}
$("editor").onsubmit = async (event) => {
  event.preventDefault();
  try {
    await api("save", {
      id: editing?.id ?? newEntryID,
      revision: editing?.revision ?? 0,
      value: value(),
    });
    reset();
    await load();
  } catch (e) {
    report(e);
  }
};
function button(text, fn) {
  const el = document.createElement("button");
  el.textContent = text;
  el.onclick = async () => {
    el.disabled = true;
    try {
      await fn();
    } catch (e) {
      report(e);
    } finally {
      el.disabled = false;
    }
  };
  return el;
}
function edit(row) {
  editing = row;
  $("kind").value = row.kind;
  $("kind").disabled = true;
  configure();
  $("name").value = row.name;
  $("body").value =
    row.steps
      ?.map((s) => [s.name, s.agent, s.instructions].join(" | "))
      .join("\n") ??
    row.body ??
    row.instructions ??
    "";
  $("slug").value = row.skill ?? row.agent ?? row.connector ?? "";
  $("task-state").value = row.status ?? "open";
  $("published").checked = row.published === true;
  $("cancel").hidden = false;
  $("name").focus();
}
async function load() {
  const data = await api("");
  $("entries").replaceChildren();
  $("timers").replaceChildren();
  for (const row of data.entries) {
    const block = document.createElement("article"),
      title = document.createElement("h3");
    title.textContent = row.name + " · " + (row.status ?? row.kind);
    block.append(
      title,
      button("Edit", () => edit(row)),
      button("Delete", async () => {
        if (!confirm("Delete " + row.name + " and its schedules?")) return;
        await api("delete", { id: row.id, revision: row.revision });
        if (editing?.id === row.id) reset();
        await load();
      }),
    );
    if (row.published) {
      const link = document.createElement("a");
      link.href = "/published/" + row.id;
      link.textContent = "Public artifact";
      block.append(link);
    }
    if (!["task", "artifact"].includes(row.kind)) {
      const brief = document.createElement("textarea");
      brief.placeholder = "Brief for this run";
      brief.setAttribute("aria-label", "Brief for " + row.name);
      const interval = document.createElement("input");
      interval.type = "number";
      interval.min = 1;
      interval.placeholder = "Interval in minutes";
      interval.setAttribute("aria-label", "Schedule interval in minutes");
      let lastRun, lastSchedule;
      block.append(
        brief,
        button("Run now", async () => {
          if (!lastRun || lastRun.brief !== brief.value)
            lastRun = { id: crypto.randomUUID(), brief: brief.value };
          const run = await api("run", { ...lastRun, operation: row.id });
          location.assign("/?run=" + run.id);
        }),
        interval,
        button("Start recurring schedule", async () => {
          if (
            !confirm(
              "Run this brief every " +
                interval.value +
                " minutes using your provider account?",
            )
          )
            return;
          const minutes = Number(interval.value);
          if (
            !lastSchedule ||
            lastSchedule.brief !== brief.value ||
            lastSchedule.minutes !== minutes
          )
            lastSchedule = {
              id: crypto.randomUUID(),
              brief: brief.value,
              minutes,
            };
          await api("schedule", { ...lastSchedule, operation: row.id });
          await load();
        }),
      );
    }
    $("entries").append(block);
  }
  for (const timer of data.schedules) {
    const line = document.createElement("p");
    line.textContent =
      (data.entries.find((e) => e.id === timer.operation)?.name ?? "") +
      " · every " +
      timer.minutes +
      " min · next " +
      new Date(timer.next).toLocaleString() +
      " ";
    line.append(
      button("Stop schedule", async () => {
        await api("unschedule", { id: timer.id });
        await load();
      }),
    );
    $("timers").append(line);
  }
}
configure();
load().catch(report);
