const $ = (id) => document.getElementById(id);
let completed = [];
let epoch = 0,
  pending,
  connection;
function reset() {
  epoch++;
  pending = null;
  $("apply").hidden = true;
  $("review").textContent = "";
}
function message(s) {
  $("status").textContent = s;
}
async function post(path, body) {
  const r = await fetch(connection.origin + "/api/computer/" + path, {
    method: "POST",
    redirect: "error",
    credentials: "omit",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer " + connection.token,
    },
    body: JSON.stringify(body),
  });
  const res = await r.json();
  if (!r.ok) throw Error(res.error || "Workspace request failed");
  return res;
}
function controls(mode, nonce, action) {
  const selector =
    "button,a[href],input:not([type]),input[type=text],input[type=search],textarea,select,[role=button]";
  function describe(e, id) {
    if (
      !e.isConnected ||
      !e.checkVisibility() ||
      e.matches(":disabled,[aria-disabled=true]") ||
      e.closest("[inert],[aria-hidden=true]")
    )
      return null;
    if (
      e.autocomplete &&
      /password|cc-|one-time|webauthn/i.test(e.autocomplete)
    )
      return null;
    const r = e.getBoundingClientRect(),
      x = r.left + r.width / 2,
      y = r.top + r.height / 2;
    const hit = document.elementFromPoint(x, y);
    if (!hit || !(e === hit || e.contains(hit))) return null;
    const write = e.matches("input,textarea") && !e.readOnly;
    const label = (
      e.getAttribute("aria-label") ||
      e.labels?.[0]?.innerText ||
      e.title ||
      e.placeholder ||
      (!write && e.innerText) ||
      ""
    )
      .trim()
      .slice(0, 160);
    return {
      id,
      label,
      role: e.getAttribute("role") || e.localName,
      write,
      press: !write && e.matches("button,a[href],[role=button]"),
    };
  }
  if (mode === "observe") {
    const nodes = [],
      items = [];
    for (const e of document.querySelectorAll(selector)) {
      const info = describe(e, nodes.length);
      if (info && (info.press || info.write)) {
        nodes.push(e);
        items.push(info);
      }
      if (nodes.length === 120) break;
    }
    globalThis.satReviewedTab = {
      nonce,
      nodes,
      items,
      href: location.href,
      destinations: nodes.map((n) =>
        [n.href || "", n.form?.action || "", n.type || ""].join("\n"),
      ),
    };
    return { app: location.origin, elements: items };
  }
  const previous = globalThis.satReviewedTab;
  delete globalThis.satReviewedTab;
  if (!previous || previous.nonce !== nonce || previous.href !== location.href)
    throw Error("The tab changed. Request a new step.");
  const node = previous.nodes[action.target],
    expected = previous.items[action.target];
  if (
    !node ||
    !expected ||
    previous.destinations[action.target] !==
      [node.href || "", node.form?.action || "", node.type || ""].join("\n") ||
    !expected[action.kind] ||
    JSON.stringify(describe(node, action.target)) !== JSON.stringify(expected)
  )
    throw Error("The control changed. Request a new step.");
  if (action.kind === "press") node.click();
  else if (action.kind === "write") {
    node.focus();
    const proto =
      node instanceof HTMLTextAreaElement
        ? HTMLTextAreaElement.prototype
        : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, "value").set.call(node, action.text);
    node.dispatchEvent(new Event("input", { bubbles: true }));
    node.dispatchEvent(new Event("change", { bubbles: true }));
  }
  return true;
}
async function tab() {
  const [t] = await chrome.tabs.query({ currentWindow: true, active: true });
  if (!t?.id || !/^https?:/.test(t.url || ""))
    throw Error("Choose a website tab first.");
  return t;
}
async function script(id, args) {
  const [r] = await chrome.scripting.executeScript({
    target: { tabId: id },
    func: controls,
    args,
  });
  if (!r?.result) throw Error("The target changed. Request a fresh step.");
  return r.result;
}
$("connect").onclick = async () => {
  try {
    reset();
    const u = new URL($("address").value);
    if (
      u.username ||
      u.password ||
      u.pathname !== "/" ||
      u.search ||
      u.hash ||
      !(
        u.protocol === "https:" ||
        (u.protocol === "http:" &&
          ["localhost", "127.0.0.1"].includes(u.hostname))
      )
    )
      throw Error("Use HTTPS or a loopback workspace address.");
    if (!/^[\w-]{43}$/.test($("key").value))
      throw Error("Enter a fresh browser pairing key.");
    if (
      !(await chrome.permissions.request({
        origins: [u.protocol + "//" + u.hostname + "/*"],
      }))
    )
      throw Error("Workspace access was declined.");
    connection = { origin: u.origin, token: $("key").value };
    await chrome.storage.session.set({ connection });
    $("next").disabled = false;
    message("Connected.");
  } catch (e) {
    message(e.message);
  }
};
$("next").onclick = async () => {
  reset();
  const serial = epoch;
  $("next").disabled = true;
  try {
    const t = await tab(),
      nonce = crypto.randomUUID();
    const observation = await script(t.id, ["observe", nonce, null]);
    const result = await post("next", {
      surface: "browser",
      task: $("task").value,
      ...observation,
      completed,
    });
    if (epoch !== serial) return;
    if (result.action.kind === "done") {
      message(result.action.message);
      return;
    }
    const el = observation.elements[result.action.target];
    if (!el || !el[result.action.kind]) throw Error("Unknown target.");
    pending = { id: t.id, nonce, result, label: el.role + " " + el.label };
    $("review").textContent =
      observation.app +
      " · " +
      result.action.kind +
      " " +
      el.role +
      " " +
      el.label +
      (result.action.kind === "write"
        ? "\nReplace contents with: " + result.action.text
        : "");
    $("apply").hidden = false;
    message("");
  } catch (e) {
    message(e.message);
  } finally {
    $("next").disabled = !connection;
  }
};
$("apply").onclick = async () => {
  const p = pending;
  reset();
  if (!p) return;
  const serial = epoch;
  try {
    if ((await tab()).id !== p.id) throw Error("The selected tab changed.");
    await post("apply", { id: p.result.id });
    if (epoch !== serial || (await tab()).id !== p.id) return;
    await script(p.id, ["apply", p.nonce, p.result.action]);
    completed.push(p.result.action.kind + " " + p.label);
    completed = completed.slice(-8);
    message("Action applied.");
  } catch (e) {
    message(e.message);
  }
};
$("task").oninput = () => {
  completed = [];
  reset();
};
for (const id of ["address", "key"])
  $(id).oninput = () => {
    reset();
    connection = null;
    $("next").disabled = true;
    chrome.storage.session.remove("connection");
  };
$("disconnect").onclick = async () => {
  reset();
  connection = null;
  $("key").value = "";
  $("next").disabled = true;
  await chrome.storage.session.remove("connection");
  message("Disconnected.");
};
({ connection } = await chrome.storage.session.get("connection"));
if (connection) {
  $("address").value = connection.origin;
  $("key").value = connection.token;
  $("next").disabled = false;
}

let handoffRun;
$("handoff").onclick = async () => {
  if (!connection) {
    message("Connect your workspace first.");
    return;
  }
  try {
    const job = await post("handoff", {});
    reset();
    completed = [];
    handoffRun = job.run;
    $("task").value = job.task;
    $("finish").hidden = false;
    message("Task loaded. Review it and request a step when ready.");
  } catch (e) {
    message(e.message);
  }
};
$("finish").onclick = async () => {
  try {
    await post("handoff", { finish: handoffRun });
    handoffRun = null;
    $("finish").hidden = true;
    reset();
    message("Marked finished in the workspace.");
  } catch (e) {
    message(e.message);
  }
};
