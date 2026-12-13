# Conversational tool release criteria

A claim of interchangeable runtimes requires independent evidence for OpenClaw, Hermes and Lightweight on the exact self-hosted release and on the hosted release. Keep this claim blocked while any cell lacks evidence. A successful model response alone cannot qualify a change.

| Required evidence | Self-hosted | Hosted |
| --- | --- | --- |
| A fresh workspace selects and switches runtimes and preserves work across restart | Required | Required |
| File search returns a fresh marker and saves the correct task exactly once | Required | Required |
| Task edit, schedule creation, interval edit, admission and stop persist | Required | Required |
| An owner can reject edits to visibility and cadence. A guest can read only an approved public artifact | Required | Required |
| Chat starts a Build, an Imagine image and a custom Factory. Check saved outputs, handoffs and run history | Required | Required |
| A paired device receives a requested action, honors local consent and records its outcome | Required | Required |
| Unauthorized writes, cross-workspace reads, stale approvals and duplicate requests fail safely | Required | Required |

Use credentials for an isolated qualification workspace. Record release digest, runtime version, run IDs, approval outcome and saved result checks without recording private content. Run the existing tests, the Chromium check, the paid runtime matrix and the paid chat check in separate disposable installations. The chat check covers a subset of these criteria. Review and scan the exact distribution and container layers before public release. Hosted qualification needs the hosted identity, policy, billing and storage paths. A local SQLite run cannot establish those results.

## Local preflight

Use an isolated checkout, Node 24, Chromium and Playwright. Run `npm ci --ignore-scripts` and then `npm run qualify:local`. If Playwright is installed separately, set SAT_PLAYWRIGHT_MODULE to its absolute index.mjs path and SAT_CHROME_PATH to the Chromium executable. The checks create temporary workspaces and use simulated provider responses. No provider account is required.

The browser suites cover the workspace shell, operations, a real Python calculation, memory recall and forgetting, and Build revisions. A successful preflight still requires the live runtime checks above before claiming parity.
