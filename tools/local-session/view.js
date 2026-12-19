"use strict";
const el = id => document.getElementById(id);
let session = location.hash.slice(1), terminal, ended = false;
history.replaceState(null, "", "/");
const note = text => { el("notice").textContent = text; };
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

async function post(path, body = new Uint8Array(), headers = {}) {
  if (!session) throw Error();
  const response = await fetch("/" + path, {
    method:"POST", keepalive:path === "end", credentials:"omit", redirect:"error", cache:"no-store",
    headers:{"Content-Type":"application/octet-stream", "X-Session":session, ...headers}, body,
  });
  if (!response.ok) throw Error();
  return response;
}
function end() {
  if (ended) return;
  ended = true;
  const stopped = post("end");
  note("Ending session…");
  session = "";
  terminal?.dispose();
  terminal = undefined;
  el("screen").replaceChildren();
  document.body.classList.remove("active");
  for (const id of ["screen","setup","api","end"]) el(id).hidden = true;
  el("draft").value = el("answer").textContent = "";
  stopped.then(() => note("Session closed. Run the local launcher to reconnect."))
    .catch(() => note("Couldn’t confirm shutdown. Check Terminal and press Ctrl+C if the launcher is still running."));
}
el("end").onclick = end;
window.addEventListener("pagehide", end);

function busy(value) {
  for (const id of ["login","open","refresh","send"]) el(id).disabled = value;
}
async function check(login) {
  busy(true);
  el("open").hidden = true;
  el("account").textContent = login ? "Finish sign-in in Terminal and your browser." : "Checking…";
  try {
    const ready = await (await post(login ? "login" : "status")).json();
    el("open").hidden = false;
    el("login").hidden = ready;
    el("refresh").hidden = ready;
    el("account").textContent = ready ? "Your local client is signed in." : "Choose a sign-in method inside the interactive client or sign in from Terminal.";
  } catch {
    el("account").textContent = "Couldn’t confirm sign-in. Check Terminal and try again.";
    el("open").hidden = false;
    el("refresh").hidden = false;
  } finally { busy(false); }
}
el("login").onclick = () => check(true);
el("refresh").onclick = () => check(false);

el("open").onclick = async () => {
  busy(true);
  try {
    await post("terminal");
    if (ended) return;
    el("api").hidden = el("setup").hidden = true;
    document.body.classList.add("active");
    const box = el("screen"), queue = [];
    box.hidden = false;
    terminal = new Terminal({fontSize:14, scrollback:1000, theme:{background:"#16171d"}});
    terminal.open(box);
    terminal.onData(data => {
      const bytes = new TextEncoder().encode(data);
      if (bytes.length > 16384 || queue.length >= 100) {
        note("Input paused. Check the text before continuing.");
        return;
      }
      queue.push(bytes);
    });
    terminal.focus();
    note("Claude Code is running locally. End the session when you’re finished.");
    let sequence = 0;
    while (!ended) {
      const cols = Math.max(32, Math.min(320, Math.floor((box.clientWidth - 36) / 8.55)));
      const rows = Math.max(8, Math.min(160, Math.floor((box.clientHeight - 22) / 17)));
      if (terminal.cols !== cols || terminal.rows !== rows) terminal.resize(cols, rows);
      const reply = await post("screen", queue.shift(), {
        "X-Sequence":String(sequence++), "X-Rows":String(rows), "X-Cols":String(cols)
      });
      if (reply.status === 200) terminal.write(new Uint8Array(await reply.arrayBuffer()));
      else await pause(queue.length ? 5 : 110);
    }
  } catch { end(); }
};

document.querySelector("form").onsubmit = async event => {
  event.preventDefault();
  const draft = el("draft");
  if (!draft.value.trim() || el("send").disabled) return;
  busy(true);
  draft.disabled = true;
  note("Waiting for a response…");
  el("answer").textContent = "";
  try {
    const res = await post("ask", new TextEncoder().encode(draft.value));
    const reader = res.body.pipeThrough(new TextDecoderStream()).getReader();
    let buffer = "", complete = false;
    while (!ended) {
      const {done, value} = await reader.read();
      if (ended) return;
      if (done) break;
      buffer += value;
      const lines = buffer.split("\n");
      buffer = lines.pop();
      for (const line of lines) {
        const event = JSON.parse(line);
        if (event.error) throw Error();
        if (event.delta) el("answer").textContent += event.delta;
        if (event.result) {
          el("answer").textContent = event.result;
          complete = true;
        }
      }
    }
    if (ended) return;
    if (!complete || buffer) throw Error();
    draft.value = "";
    note("Reply complete.");
  } catch {
    if (!ended) note("Couldn’t confirm completion. Check usage before sending again.");
  } finally { if (!ended) { busy(false); draft.disabled = false; } }
};
async function start() {
  try {
    const challenge = await (await post("pair")).text();
    if (ended) return;
    el("account").textContent = "To pair this tab, type " + challenge + " in the Terminal window that started this session.";
    const paired = await (await post("confirm")).json();
    if (ended) return;
    session = paired.session;
    el("end").hidden = false;
    el("api").hidden = !paired.api;
    if (paired.provider && paired.provider !== "default") {
      el("help").textContent = "Native provider selected in Terminal: " + paired.provider +
        ". Your provider bills you directly. Verify the active account inside the client.";
    }
    await check(false);
  } catch {
    el("account").textContent = "Pairing failed or expired. Restart the launcher in Terminal.";
    session = "";
  }
}
start();
