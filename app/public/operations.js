const $ = (id) => document.getElementById(id);
const category = location.pathname.slice(1);
const defaults = {
 tasks:["task","Tasks"],agents:["delegation","Agents"],artifacts:["artifact","Artifacts"],
 factories:["factory","Factories"],automations:["workflow","Automations"],workflows:["workflow","Workflows"],
 pulses:["pulse","Pulses"],skills:["skill","Skills"],connectors:["connector","Connectors"]
};
const preset=Object.hasOwn(defaults,category)?defaults[category]:undefined;
if(preset){
 $("work-title").textContent=preset[1];
 $("kind").value=preset[0];
 $("kind").closest("label").hidden=category!=="automations";
 const help={agents:"Define an agent handoff by role and give it instructions.",connectors:"Enter the name of a connector configured on your server. Secrets stay on the server.",factories:"Give each step a name, agent role, and instructions. Each agent receives the previous output.",automations:"Save a workflow or choose a pulse, then set an interval on the saved item."};
 $("work-context").textContent=help[category]||"";
  if(category==="agents"){
    $("slug").placeholder="researcher";
    $("body").placeholder="What should this agent do when another agent hands off a brief?";
  }
  if(category==="factories"){
  const link=document.createElement("a");link.href="/factory";link.textContent="Run the built-in Factory";$("work-context").append(" ",link);
 }
}
const visualSteps=["workflows","factories","automations","operations"].includes(category);
const modelLabel=id=>!id?"Workspace default":id.startsWith("extra/")?
  id.slice(6)+" · Additional API key":id.startsWith("chatgpt/")?
  id.slice(8)+" · ChatGPT plan":id+" · Workspace API key";
function chooseModel(id=""){
  const picker=$("agent-model");
  if(id&&![...picker.options].some(o=>o.value===id))picker.add(new Option(id+" · unavailable",id));
  picker.value=id;
}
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
  $("agent-choice").hidden=kind!=="delegation";
  $("slug-label").hidden = !["skill", "delegation", "connector"].includes(kind);
  $("step-fields").disabled=$("step-fields").hidden=!visualSteps||!["workflow","factory"].includes(kind);
  $("body-label").hidden = !$("step-fields").hidden || ["skill", "connector"].includes(kind);
  $("due-label").hidden = kind !== "task";
  $("state-label").hidden = kind !== "task";
  $("publish-label").hidden = kind !== "artifact";
  if (kind==="connector" && !$("connector-names")) {
    const options=document.createElement("datalist");options.id="connector-names";$("slug-label").append(options);
    fetch("/api/connector-names").then(async r=>{
      if(!r.ok) throw Error("Connector configuration unavailable.");
      const {names}=await r.json();
      for(const name of names) options.append(new Option(name,name));
      if(!names.length && category==="connectors")$("status").textContent="No configured connectors yet. Mount your credentials file on the server to get started.";
    }).catch(report);
  }
  if(kind==="connector") $("slug").setAttribute("list","connector-names");
  else $("slug").removeAttribute("list");
}
function reset() {
  editing = undefined;
  newEntryID = crypto.randomUUID();
  $("editor").reset();
  if(visualSteps){$("steps-json").value="";window.dispatchEvent(new CustomEvent("sat:steps"));}
  if(preset) $("kind").value=preset[0];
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
    if(visualSteps){
      const steps=JSON.parse($("steps-json").value||"[]");
      const incomplete=steps.findIndex(step=>!step.name.trim() || !step.instructions.trim() || !/^[a-z0-9][a-z0-9_-]{0,63}$/.test(step.agent));
      if(incomplete>=0 || !steps.length)throw Error("Complete step "+(Math.max(0,incomplete)+1)+" with a lowercase role, name and instructions.");
      return {kind,name,steps};
    }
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
    return { kind, name, agent: $("slug").value, instructions: body, agentModel:$("agent-model").value||undefined };
  if (kind === "pulse") return { kind, name, instructions: body };
  if (kind === "artifact")
    return { kind, name, body, published: $("published").checked };
  return { kind, name, body, status: $("task-state").value, dueAt: $("due").value ? new Date($("due").value).toISOString() : null };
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
  if(visualSteps){$("steps-json").value=JSON.stringify(row.steps||[]);window.dispatchEvent(new CustomEvent("sat:steps",{detail:row.steps}));}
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
  chooseModel(row.agentModel);
  $("slug").value = row.skill ?? row.agent ?? row.connector ?? "";
  if (row.dueAt) {
    const date = new Date(row.dueAt);
    $("due").value = new Date(date.getTime() - date.getTimezoneOffset()*60000).toISOString().slice(0,16);
  } else $("due").value = "";
  $("task-state").value = row.status ?? "open";
  $("published").checked = row.published === true;
  $("cancel").hidden = false;
  $("name").focus();
}
async function load() {
  if (category==="tasks") {
    $("editor").hidden=true;
    window.dispatchEvent(new Event("sat:refresh-tasks"));
    return;
  }
  const data = await api("");
  const previous=$("agent-model").value;
  $("agent-model").replaceChildren(new Option("Workspace default",""),...(data.agentModels||[]).map(m=>new Option(m.label,m.id)));
  chooseModel(previous);
  window.satAgentOptions={models:data.agentModels||[],agents:data.entries.filter(e=>e.kind==="delegation")};
  window.dispatchEvent(new Event("sat:agent-options"));
  $("entries").replaceChildren();
  $("timers").replaceChildren();
  for (const row of data.entries) {
    if (preset && (category==="automations" ? ["task","artifact"].includes(row.kind) : row.kind!==preset[0])) continue;
    const block = document.createElement("article"),
      title = document.createElement("h3");
    title.textContent = row.name + " · " + (row.status ?? row.kind);
    block.append(
      title,
      button("Edit", () => edit(row)),
      button("Delete", async () => {
        if (!await window.satConfirm("Delete " + row.name + " and its schedules?")) return;
        await api("delete", { id: row.id, revision: row.revision });
        if (editing?.id === row.id) reset();
        await load();
      }),
    );
    if(row.kind==="delegation"){
      const role=document.createElement("p");role.textContent="@"+row.agent+" · "+modelLabel(row.agentModel)+" · "+row.instructions;title.after(role);
    }
    if(row.kind==="factory" || row.kind==="workflow"){
      const list=document.createElement("ol");
      for(const step of row.steps){
        const li=document.createElement("li");
        li.textContent=step.name+" · @"+step.agent+" · "+modelLabel(step.agentModel);
        list.append(li);
      }
      title.after(list);
    }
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
          const run = await api("run", { ...lastRun, operation: row.id, revision:row.revision });
          location.assign("/?run=" + run.id);
        }),
        interval,
        button("Start recurring schedule", async () => {
          if (
            !await window.satConfirm(
              "Run this brief every " +
                interval.value +
                " minutes? Each run may use plan credits or incur API charges. " +
                (row.steps?.map(s=>modelLabel(s.agentModel)).join(", ")||modelLabel(row.agentModel))+
                (row.kind==="factory"?" plus workspace intake and review.":"."),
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
          await api("schedule", { ...lastSchedule, operation: row.id,revision:row.revision });
          await load();
        }),
      );
    }
    if(row.kind==="task" || row.kind==="artifact"){
      const detail=document.createElement("p"); detail.textContent=row.body; title.after(detail);
    }
    $("entries").append(block);
  }
  for (const timer of data.schedules) {
    if (preset && category!=="automations" && !data.entries.some(e=>e.id===timer.operation && e.kind===preset[0])) continue;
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
if(preset && ["task","artifact"].includes(preset[0])){
 $("timers").previousElementSibling.hidden=true;
 $("timers").hidden=true;
}
if(category==="tasks") {
  $("entries").hidden=true;
  $("entries").previousElementSibling.hidden=true;
  $("editor").hidden=true;
  function begin(detail){
    reset();
    $("editor").hidden=false;
    $("cancel").hidden=false;
    if(detail?.id)edit(detail);
    else $("task-state").value=detail?.status||"open";
    $("name").focus();
  }
  window.addEventListener("sat:task-form",event=>begin(event.detail));
  $("cancel").onclick=()=>{reset();$("editor").hidden=true};
} else load().catch(report);
