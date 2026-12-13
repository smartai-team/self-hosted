const $ = (id) => document.getElementById(id);
async function request(path, body) {
  const r = await fetch(
    "/api/computer/" + path,
    body
      ? {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify(body),
        }
      : {},
  );
  const data = await r.json();
  if (!r.ok) throw Error(data.error);
  return data;
}
const report = (e) => ($("status").textContent = e.message);
let shown;
async function refresh() {
  const rows = await request("sessions");
  $("sessions").replaceChildren();
  if (!rows.some((s) => s.id === shown)) {
    $("connection").hidden = true;
    $("key").value = "";
  }
  for (const s of rows) {
    const row = document.createElement("p"),
      button = document.createElement("button");
    button.textContent = "Disconnect";
    button.onclick = () =>
      request("revoke", { id: s.id }).then(refresh).catch(report);
    row.append(
      [
        s.surface === "desktop" ? "Mac" : "Browser",
        s.busy ? "Planning a step" : null,
        {
          waiting_for_owner: "Waiting for pickup",
          accepted_by_owner: "Task picked up",
          owner_finished: "Marked finished",
        }[s.handoff],
        s.remaining + " of 30 requests left",
        "Expires " + new Date(s.expires).toLocaleTimeString(),
      ]
        .filter(Boolean)
        .join(" · ") + " ",
      button,
    );
    $("sessions").append(row);
  }
  if (!rows.length) $("sessions").textContent = "No paired sessions.";
}
$("pair").onsubmit = async (e) => {
  e.preventDefault();
  try {
    const choice = $("surface").value;
    const s = await request("pair", {
      surface: choice === "workspace-browser" ? "browser" : choice,
    });
    shown = s.id;
    $("connection").hidden = false;
    $("key").value = s.token;
    $("address").value =
      choice === "workspace-browser"
        ? "http://127.0.0.1:3781"
        : location.origin;
    $("mac").hidden = choice !== "desktop";
    $("viewer").hidden = choice !== "workspace-browser";
    $("guide").textContent =
      choice === "desktop"
        ? "Open the companion and choose a running Mac app."
        : choice === "workspace-browser"
          ? "Open the viewer, enter its password, then press Ctrl+Shift+Y on the website tab to pair the SAT extension. You can take over by closing the extension and using the viewer directly."
          : "Open the SAT Agent Computer extension on the tab you want to control.";
    await refresh();
  } catch (err) {
    report(err);
  }
};
$("copy").onclick = () =>
  navigator.clipboard
    .writeText($("key").value)
    .then(() => ($("status").textContent = "Pairing key copied."))
    .catch(report);
$("refresh").onclick = () => refresh().catch(report);
refresh().catch(report);

request("config")
  .then(({ viewerPort }) => {
    if (viewerPort) {
      $("surface").add(
        new Option("Workspace Chromium desktop", "workspace-browser"),
      );
      $("viewer").href =
        "http://127.0.0.1:" + viewerPort + "/vnc.html?autoconnect=true";
    }
  })
  .catch(report);
