import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import vm from "node:vm";
import { computerSessions } from "./computer.mjs";

const panel = await readFile(
  new URL("../clients/chrome/panel.js", import.meta.url),
  "utf8",
);
const html = await readFile(
  new URL("../clients/chrome/panel.html", import.meta.url),
  "utf8",
);

// Exercise both popup handlers and the injected code against an in-memory
// document. No live browser, permissions, timers, or provider requests.
async function fixture() {
  const ui = Object.fromEntries(
    [...html.matchAll(/id="(\w+)"/g)].map(([, id]) => [id, {}]),
  );
  const state = {
    url: "https://fixture.invalid/home?private=1",
    id: "doc-1",
    secure: false,
    inputs: 0,
    scrolls: 0,
    tab: 3,
    now: 0,
    calls: [],
  };
  const button = {
    localName: "button",
    isConnected: true,
    title: "Continue",
    checkVisibility: () => true,
    matches: (selector) => selector.startsWith("button,"),
    closest: () => null,
    getAttribute: () => null,
    getBoundingClientRect: () => ({ left: 0, top: 0, width: 40, height: 40 }),
    click: () => {
      state.inputs++;
      state.afterInput?.();
    },
  };
  const document = {
    visibilityState: "visible",
    scrollingElement: {
      clientHeight: 500,
      scrollHeight: 5000,
      scrollTop: 0,
      scrollBy({ top, behavior }) {
        assert.equal(top, 400);
        assert.equal(behavior, "instant");
        state.scrolls++;
        this.scrollTop += top;
        state.afterScroll?.();
      },
    },
    getElementById: (id) => ui[id],
    querySelectorAll: () => (state.empty ? [] : [button]),
    querySelector: () => (state.secure ? {} : null),
    elementFromPoint: () => button,
  };
  const chrome = {
    storage: {
      session: {
        get: async () => ({
          connection: { origin: "https://workspace.invalid", token: "test" },
        }),
        remove: async () => {},
      },
    },
    tabs: { query: async () => [{ id: state.tab, url: state.url }] },
    scripting: {
      executeScript: async ({ target, func, args }) => {
        assert.equal(target.tabId, 3);
        if (target.documentIds && !target.documentIds.includes(state.id))
          throw Error("Target document has changed");
        return [{ documentId: state.id, result: func(...args) }];
      },
    },
  };
  async function fetch(url, options) {
    const path = new URL(url).pathname.split("/").pop();
    state.calls.push({ path, body: JSON.parse(options.body) });
    await state.wait?.(path);
    if (state.server) {
      const body = JSON.parse(options.body);
      try {
        const result =
          path === "next"
            ? await state.server.next(state.token, body)
            : state.server.consume(state.token, body.id);
        return { ok: true, json: async () => result };
      } catch (e) {
        return { ok: false, json: async () => ({ error: e.message }) };
      }
    }
    return {
      ok: true,
      json: async () =>
        path === "next"
          ? {
              id: String(state.calls.length),
              action: state.actions?.shift() ?? { kind: "press", target: 0 },
              remaining: state.remaining ?? 25,
            }
          : { ok: true },
    };
  }
  await vm.runInNewContext("(async () => {\n" + panel + "\n})()", {
    document,
    chrome,
    fetch,
    crypto,
    Date: { now: () => state.now },
    AbortController,
    URL,
    setTimeout: (fn) => fn(),
    get location() {
      return new URL(state.url);
    },
  });
  ui.task.value = "Proceed";
  return { ui, state, button, document };
}

test("continue requests one fresh proposal and never applies the second without review", async () => {
  const { state, ui, button } = await fixture();
  await ui.next.onclick();
  assert.equal(state.inputs, 0);
  assert.match(ui.review.textContent, /Step 1.*\nPress button Continue/);
  state.afterInput = () => {
    button.title = "Confirm";
  };
  await ui.continue.onclick();
  assert.deepEqual(
    state.calls.map((c) => c.path),
    ["next", "apply", "next"],
  );
  assert.deepEqual(state.calls[2].body.completed, ["press button Continue"]);
  assert.equal(state.calls[2].body.elements[0].label, "Confirm");
  assert.doesNotMatch(JSON.stringify(state.calls), /private=1/);
  assert.equal(state.inputs, 1);
  assert.match(ui.review.textContent, /Step 2.*\nPress button Confirm/);
  ui.stop.onclick();
  await ui.apply.onclick();
  assert.equal(state.inputs, 1);
  assert.equal(ui.apply.hidden, true);
});

for (const change of ["url", "id", "secure"]) {
  test(
    "continuation stops before sharing after changed " + change,
    async () => {
      const { ui, state } = await fixture();
      await ui.next.onclick();
      state.afterInput = () => {
        state[change] =
          change === "secure" ? true : "https://fixture.invalid/changed";
      };
      await ui.continue.onclick();
      assert.equal(state.inputs, 1);
      assert.deepEqual(
        state.calls.map((c) => c.path),
        ["next", "apply"],
      );
      assert.equal(ui.apply.hidden, true);
    },
  );
}

test("changed control prevents input and a follow-up request", async () => {
  const { state, ui, button } = await fixture();
  await ui.next.onclick();
  button.title = "Another task";
  await ui.continue.onclick();
  assert.equal(state.inputs, 0);
  assert.match(ui.status.textContent, /control changed/);
  assert.equal(state.calls.length, 2);
});

test("cancel while approval is pending prevents late input and further planning", async () => {
  const { state, ui } = await fixture();
  await ui.next.onclick();
  const waiting = Promise.withResolvers(),
    release = Promise.withResolvers();
  state.wait = () => {
    waiting.resolve();
    return release.promise;
  };
  const applying = ui.continue.onclick();
  await waiting.promise;
  ui.stop.onclick();
  release.resolve();
  await applying;
  assert.equal(state.inputs, 0);
  assert.equal(state.calls.length, 2);
  assert.match(ui.status.textContent, /Stopped/);
});

test("editing the task drops history and discards a pending proposal", async () => {
  const { state, ui } = await fixture();
  await ui.next.onclick();
  await ui.continue.onclick();
  assert.match(ui.status.textContent, /Same control/);
  ui.task.value = "Start over";
  ui.task.oninput();
  assert.equal(ui.apply.hidden, true);
  assert.equal(ui.steps.textContent, "");
  await ui.next.onclick();
  assert.deepEqual(state.calls.at(-1).body.completed, []);
  assert.equal(state.inputs, 1);
});

test("single input consumes only the current approval and the last step hides continue", async () => {
  const { state, ui } = await fixture();
  state.remaining = 0;
  await ui.next.onclick();
  assert.equal(ui.continue.hidden, true);
  assert.equal(ui.apply.hidden, false);
  await Promise.all([ui.apply.onclick(), ui.apply.onclick()]);
  assert.equal(state.inputs, 1);
  assert.deepEqual(
    state.calls.map((c) => c.path),
    ["next", "apply"],
  );
});

test("disconnect while a proposal is pending prevents late review or input", async () => {
  const { state, ui } = await fixture();
  const waiting = Promise.withResolvers(),
    release = Promise.withResolvers();
  state.wait = () => {
    waiting.resolve();
    return release.promise;
  };
  const planning = ui.next.onclick();
  await waiting.promise;
  await ui.disconnect.onclick();
  release.resolve();
  await planning;
  assert.equal(ui.apply.hidden, true);
  assert.equal(ui.next.disabled, true);
  assert.equal(ui.review.textContent, "");
  assert.equal(ui.key.value, "");
  assert.equal(ui.task.value, "");
  assert.equal(state.inputs, 0);
});

test("a protected control is never offered to the planner", async () => {
  const { state, ui, button } = await fixture();
  button.autocomplete = "one-time-code";
  await ui.next.onclick();
  assert.equal(state.inputs, 0);
  assert.equal(state.calls.length, 0);
  assert.equal(ui.apply.hidden, true);
});

test("a page switched after review cannot dispatch an input to the replacement document", async () => {
  const { state, ui } = await fixture();
  await ui.next.onclick();
  state.id = "replacement-doc";
  await ui.apply.onclick();
  assert.equal(state.inputs, 0);
  assert.match(ui.status.textContent, /document has changed/);
});

const scroll = { kind: "scroll" };

test("find searches an empty first view and pauses at a press until owner review", async () => {
  const { state, ui, button } = await fixture();
  state.actions = [scroll, scroll];
  state.empty = true;
  state.afterScroll = () => {
    state.empty = false;
    button.title = state.scrolls === 2 ? "Send" : "Previous";
  };
  await ui.find.onclick();
  assert.equal(state.scrolls, 2);
  assert.equal(state.inputs, 0);
  assert.match(ui.review.textContent, /Press button Send/);
  assert.deepEqual(
    state.calls.map((c) => c.path),
    ["next", "apply", "next", "apply", "next"],
  );
  assert.deepEqual(
    state.calls.filter((c) => c.path === "next").map((c) => c.body.scrollsLeft),
    [3, 2, 1],
  );
  assert.doesNotMatch(
    JSON.stringify(state.calls),
    /private=1|scrollTop|canScroll|until/,
  );
  await ui.continue.onclick();
  assert.equal(state.inputs, 1);
  assert.equal(state.calls.at(-1).body.scrollsLeft, undefined);
});

test("search never extends the three-scroll scope even when requested", async () => {
  const { state, ui } = await fixture();
  state.actions = [scroll, scroll, scroll, scroll];
  await ui.find.onclick();
  assert.equal(state.scrolls, 3);
  assert.equal(state.calls.length, 7);
  assert.equal(state.calls.at(-1).body.scrollsLeft, undefined);
  assert.equal(state.inputs, 0);
  assert.equal(ui.apply.hidden, true);
});

test("no implicit search or planner-directed scroll arguments", async () => {
  const { state, ui, document } = await fixture();
  state.actions = [scroll, { ...scroll, target: 0 }, scroll];
  await ui.next.onclick();
  await ui.find.onclick();
  document.scrollingElement.scrollHeight = 500;
  await ui.find.onclick();
  assert.equal(state.calls.length, 3);
  assert.equal(state.scrolls, 0);
  assert.equal(state.inputs, 0);
});

for (const change of [
  "secure",
  "tab",
  "url",
  "id",
  "hidden",
  "stop",
  "expired",
  "moved",
  "task",
]) {
  test("find refuses a queued scroll on " + change, async () => {
    const { state, ui, document } = await fixture();
    state.actions = [scroll];
    state.wait = (path) => {
      if (path !== "apply") return;
      switch (change) {
        case "hidden":
          document.visibilityState = "hidden";
          break;
        case "stop":
          ui.stop.onclick();
          break;
        case "task":
          ui.task.oninput();
          break;
        case "expired":
          state.now = 90_000;
          break;
        case "moved":
          document.scrollingElement.scrollTop = 200;
          break;
        case "url":
          state.url += "#changed";
          break;
        default:
          state[change] = 4;
      }
    };
    await ui.find.onclick();
    assert.equal(state.calls.length, 2);
    assert.equal(state.scrolls, 0);
    assert.equal(state.inputs, 0);
    assert.equal(ui.apply.hidden, true);
  });
}

test("a protected page blocks both initial and repeated automatic observations", async () => {
  const { state, ui } = await fixture();
  state.secure = true;
  await ui.find.onclick();
  assert.equal(state.calls.length, 0);
  state.secure = false;
  state.actions = [scroll];
  state.afterScroll = () => {
    state.secure = true;
  };
  await ui.find.onclick();
  assert.equal(state.calls.length, 2);
  assert.equal(state.scrolls, 1);
  assert.equal(state.inputs, 0);
});

test("paired planner searches for an editable field and stops with the proposed replacement", async () => {
  const { state, ui, button } = await fixture();
  state.afterScroll = () => {
    button.localName = "input";
    button.title = "Name";
    button.matches = (query) => query === "input,textarea";
  };
  state.server = computerSessions({
    configured: () => true,
    run: async (_, { prompt }) => {
      const { elements } = JSON.parse(prompt);
      return JSON.stringify(
        elements[0].write
          ? { kind: "write", target: 0, text: "Fixture" }
          : scroll,
      );
    },
  });
  state.token = state.server.pair("browser").token;
  await ui.find.onclick();
  assert.equal(state.scrolls, 1);
  assert.equal(state.inputs, 0);
  assert.match(
    ui.review.textContent,
    /Replace input Name\nNew contents: Fixture/,
  );
  assert.equal(state.server.list()[0].remaining, 28);
  assert.deepEqual(
    state.calls.map((c) => c.path),
    ["next", "apply", "next"],
  );
});

test("revoking a paired browser before scroll authorization prevents navigation", async () => {
  const { state, ui } = await fixture();
  state.server = computerSessions({
    configured: () => true,
    run: async () => JSON.stringify(scroll),
  });
  const pair = state.server.pair("browser");
  state.token = pair.token;
  state.wait = (path) => {
    if (path === "apply") state.server.revoke(pair.id);
  };
  await ui.find.onclick();
  assert.equal(state.scrolls, 0);
  assert.equal(state.inputs, 0);
  assert.match(ui.status.textContent, /Pair again/);
});
