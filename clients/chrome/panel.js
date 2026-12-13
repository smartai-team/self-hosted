const $ = (id) => document.getElementById(id);
let completed = [],
  applied = 0,
  scope;
let handoffRun, request;
function forgetSteps() {
  completed = [];
  applied = 0;
  scope = null;
  $("steps").textContent = "";
  $("history").hidden = true;
}
function render(busy = false) {
  $("origin").textContent = connection?.origin || "Pair workspace";
  $("connect").disabled = busy;
  $("disconnect").hidden = !connection;
  $("find").disabled =
    $("next").disabled =
    $("handoff").disabled =
    $("finish").disabled =
      busy || !connection;
  $("apply").hidden = !pending;
  $("notice").hidden = $("continue").hidden =
    !pending || !pending.result.remaining;
  $("stop").hidden = !pending && !busy;
  $("stop").textContent = busy ? "Stop waiting" : "Discard";
  $("finish").hidden = !handoffRun;
}
let epoch = 0,
  pending,
  connection;
function reset() {
  epoch++;
  pending = null;
  request?.abort();
  request = null;
  render();
  $("review").textContent = "";
}
function message(s) {
  $("status").textContent = s;
}
function start(status) {
  reset();
  request = new AbortController();
  render(true);
  message(status);
  return epoch;
}
async function post(path, body) {
  const r = await fetch(connection.origin + "/api/computer/" + path, {
    method: "POST",
    signal: request.signal,
    redirect: "error",
    credentials: "omit",
    headers: {
      "content-type": "application/json",
      authorization: "Bearer " + connection.token,
    },
    body: JSON.stringify(body),
  });
  const res = await r.json();
  if (!r.ok) {
    const reason = {
      PROPOSAL_STALE: "Approval expired. Request a new step.",
      SESSION_EXPIRED: "Pair again with a fresh key from Agent Computer.",
      SESSION_BUSY_OR_LIMIT:
        "The workspace is busy or out of steps. Refresh session status in Agent Computer.",
      NO_PENDING_TASK: "No chat task is waiting for this pairing.",
      TASK_CHANGED: "The chat task changed. Pick it up again.",
    }[res.error];
    throw Error(reason || "Workspace request failed.");
  }
  return res;
}
function controls(mode, nonce, action, expectedURL, continuing, search) {
  const root = document.scrollingElement;
  const canScroll = () =>
    root &&
    root.clientHeight > 0 &&
    root.scrollHeight - root.scrollTop - root.clientHeight > 1;
  function checkSearch(scope) {
    if (!scope) return;
    if (
      scope.until <= Date.now() ||
      (scope.top != null && scope.top !== root?.scrollTop)
    )
      throw Error("Search expired or page moved. Start again.");
  }
  function checkPrivate() {
    if (
      document.querySelector(
        'input[type=password], [autocomplete*="password" i], [autocomplete*="cc-" i], [autocomplete*="one-time" i], [autocomplete*="webauthn" i]',
      )
    )
      throw Error("Check this form manually before requesting a new step.");
  }
  const selector =
    "button,a[href],input:not([type]),input[type=text],input[type=search],textarea,select,[role=button]";
  function describe(e, id) {
    if (
      !e.isConnected ||
      !e.checkVisibility({ opacityProperty: true, visibilityProperty: true }) ||
      e.matches(
        "input:not([type=text]):not([type=search])[type], [contenteditable]",
      ) ||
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
      role: (e.getAttribute("role") || e.localName).slice(0, 70),
      write,
      press: !write && e.matches("button,a[href],[role=button]"),
    };
  }
  if (mode === "observe") {
    if (expectedURL !== location.href || document.visibilityState !== "visible")
      throw Error("The tab changed. Request a new step.");
    if (continuing || search) checkPrivate();
    checkSearch(search);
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
      search: search && { ...search, top: root?.scrollTop },
      destinations: nodes.map((n) =>
        [n.href || "", n.form?.action || "", n.type || ""].join("\n"),
      ),
    };
    return {
      app: location.origin,
      elements: items,
      canScroll: Boolean(search?.left && canScroll()),
    };
  }
  const previous = globalThis.satReviewedTab;
  delete globalThis.satReviewedTab;
  if (
    !previous ||
    previous.nonce !== nonce ||
    previous.href !== location.href ||
    document.visibilityState !== "visible"
  )
    throw Error("The tab changed. Request a new step.");
  if (mode === "scroll") {
    // No planner target, coordinates or event payload enter this path.
    checkPrivate();
    checkSearch(previous.search);
    if (!previous.search?.left || !canScroll())
      throw Error("No more page below. Take over manually.");
    const before = root.scrollTop;
    root.scrollBy({
      top: Math.floor(root.clientHeight * 0.8),
      behavior: "instant",
    });
    if (root.scrollTop <= before)
      throw Error("The page didn’t scroll. Take over manually.");
    return { top: root.scrollTop };
  }
  if (mode !== "apply") throw Error("Unknown operation.");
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
    if (
      location.href !== previous.href ||
      JSON.stringify(describe(node, action.target)) !== JSON.stringify(expected)
    )
      throw Error("The field changed on focus. Request a new step.");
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
async function script(id, args, documentId) {
  const [r] = await chrome.scripting.executeScript({
    target: documentId
      ? { tabId: id, documentIds: [documentId] }
      : { tabId: id },
    func: controls,
    args,
  });
  if (!r?.result) throw Error("The target changed. Request a fresh step.");
  return r;
}
$("connect").onclick = async () => {
  const serial = start("Connecting…");
  try {
    const token = $("key").value;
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
    if (serial !== epoch) return;
    connection = { origin: u.origin, token };
    await chrome.storage.session.set({ connection });
    if (serial === epoch) {
      $("workspace").open = false;
      message("Pairing saved. Request a step to verify it.");
    }
  } catch (e) {
    if (serial === epoch) message(e.message);
  } finally {
    if (serial === epoch) render();
  }
};

async function suggest(previous, search) {
  const task = $("task").value.trim();
  if (!task) return message("Enter a task for this tab.");
  const serial = start(
    search ? "Looking for a control…" : "Checking this page…",
  );
  try {
    const t = await tab();
    if (serial !== epoch) return;
    if (previous && (t.id !== previous.id || t.url !== previous.url))
      throw Error(
        "Page changed. Review the new page before requesting another step.",
      );
    const nonce = crypto.randomUUID();
    const { documentId, result: observation } = await script(
      t.id,
      ["observe", nonce, null, t.url, Boolean(previous), search ?? null],
      previous?.documentId,
    );
    if (serial !== epoch) return;
    if (
      !documentId ||
      observation.app !== new URL(t.url).origin ||
      (previous && previous.documentId !== documentId)
    )
      throw Error("Document changed. Request a new step.");
    if (scope?.documentId !== documentId || scope.url !== t.url) forgetSteps();
    scope = { documentId, url: t.url };
    if (search && Date.now() >= search.until)
      throw Error("Search expired. Check the page and start again.");
    const { canScroll, app, elements } = observation;
    const scrollsLeft = search?.left && canScroll ? search.left : 0;
    if (!elements.length && !scrollsLeft)
      throw Error(
        "No supported controls in view. Scroll or take over manually.",
      );
    message(
      search
        ? "Checking view " + (4 - search.left) + " of 4…"
        : "Requesting step " + (applied + 1) + "…",
    );
    const result = await post("next", {
      surface: "browser",
      task,
      app,
      elements,
      ...(scrollsLeft ? { scrollsLeft } : {}),
      completed,
    });
    if (epoch !== serial) return;
    if (search && Date.now() >= search.until)
      throw Error("Search expired. Check the page and start again.");
    if (result.action.kind === "scroll") {
      if (
        !scrollsLeft ||
        !(result.remaining > 0) ||
        Object.keys(result.action).length !== 1
      )
        throw Error("Cannot scroll further. Review this page.");
      // Consume one expiring ticket first so a revoked pairing cannot continue.
      await post("apply", { id: result.id });
      if (serial !== epoch) return;
      const current = await tab();
      if (serial !== epoch) return;
      if (current.id !== t.id || current.url !== t.url)
        throw Error("The selected tab changed.");
      const moved = await script(t.id, ["scroll", nonce], documentId);
      if (serial !== epoch) return;
      await new Promise((resolve) => setTimeout(resolve, 400));
      if (serial !== epoch) return;
      return suggest(
        { id: t.id, url: t.url, documentId },
        { ...search, left: scrollsLeft - 1, top: moved.result.top },
      );
    }
    if (result.action.kind === "done") {
      message("Planner stopped. " + result.action.message);
      return;
    }
    const el = observation.elements[result.action.target];
    const { kind, text } = result.action;
    if (
      !["press", "write"].includes(kind) ||
      !el?.[kind] ||
      (kind === "write" &&
        (!text || typeof text !== "string" || text.length > 2000))
    )
      throw Error("Unknown action or target.");
    const label = el.role + " " + el.label;
    const summary = (kind + " " + label).slice(0, 240);
    pending = { id: t.id, url: t.url, documentId, nonce, result, summary };
    $("review").textContent =
      "Step " +
      (applied + 1) +
      " · " +
      observation.app +
      (search ? " · View " + (4 - search.left) : "") +
      "\n" +
      (kind === "write" ? "Replace " : "Press ") +
      label +
      (kind === "write" ? "\nNew contents: " + text : "");
    message(
      completed.at(-1) === summary
        ? "Same control as last time. Check the page before repeating."
        : "Review this action. Approval expires within 90 seconds.",
    );
  } catch (e) {
    if (serial === epoch) message(e.message);
  } finally {
    if (serial === epoch) render();
  }
}
async function apply(again) {
  const p = pending;
  if (!p) return;
  const serial = start("Checking your approval…");
  try {
    const t = await tab();
    if (epoch !== serial) return;
    if (t.id !== p.id || t.url !== p.url)
      throw Error("The selected tab changed.");
    await post("apply", { id: p.result.id });
    const current = await tab();
    if (epoch !== serial) return;
    if (current.id !== p.id || current.url !== p.url)
      throw Error("The selected tab changed.");
    // Once input is dispatched it cannot be cancelled. Never retry an uncertain action.
    $("stop").hidden = true;
    await script(p.id, ["apply", p.nonce, p.result.action], p.documentId);
    if (epoch !== serial) return;
    completed = [...completed, p.summary].slice(-8);
    applied++;
    $("history").hidden = false;
    $("progress").textContent = "Actions sent for this task · " + applied;
    $("steps").textContent = completed.join("\n");
    message("Action sent. Check the page for the result.");
    if (again) {
      render(true);
      await new Promise((resolve) => setTimeout(resolve, 400));
      if (epoch === serial) await suggest(p);
    }
  } catch (e) {
    if (serial === epoch)
      message(e.message + " Check the page before retrying.");
  } finally {
    if (serial === epoch) render();
  }
}
$("next").onclick = () => suggest();
$("find").onclick = () =>
  suggest(null, { left: 3, until: Date.now() + 90_000 });
$("apply").onclick = () => apply(false);
$("continue").onclick = () => apply(true);
$("stop").onclick = () => {
  reset();
  message(
    "Stopped. No further steps will be requested. Check the page for any input already sent.",
  );
};
$("task").oninput = () => {
  handoffRun = null;
  forgetSteps();
  reset();
  message("");
};
function disconnect() {
  connection = handoffRun = null;
  $("workspace").open = true;
  forgetSteps();
  reset();
  message("Disconnected.");
  return chrome.storage.session.remove("connection");
}
$("address").oninput = () => {
  $("key").value = "";
  return disconnect();
};
$("key").oninput = disconnect;
$("disconnect").onclick = () => {
  $("key").value = $("task").value = "";
  return disconnect();
};
async function handoff(finish) {
  if (!connection || (finish && !handoffRun)) return;
  const serial = start(finish ? "Marking finished…" : "Picking up task…");
  try {
    const job = await post("handoff", finish ? { finish: handoffRun } : {});
    if (serial !== epoch) return;
    forgetSteps();
    handoffRun = finish ? null : job.run;
    if (!finish) $("task").value = job.task;
    message(
      finish
        ? "Marked finished in the workspace."
        : "Task loaded. Review it and request a step when ready.",
    );
  } catch (e) {
    if (serial === epoch) message(e.message);
  } finally {
    if (serial === epoch) render();
  }
}
$("handoff").onclick = () => handoff(false);
$("finish").onclick = () => handoff(true);
render();
const saved = await chrome.storage.session.get("connection");
if (saved.connection && !epoch) {
  connection = saved.connection;
  $("workspace").open = false;
  $("address").value = connection.origin;
  $("key").value = connection.token;
  render();
}
