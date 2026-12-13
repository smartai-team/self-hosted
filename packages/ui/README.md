# Workspace interface

The browser client and both Apple clients in self-hosted mode load this interface from the owner's server. Native Cloud screens use SwiftUI.

The web client uses an allowlisted snapshot of Cloud’s React controls, theme system, icons, navigation classes, task columns, Factory graph styling and Imagine heading. The dashboard, owner controls, board, step editor and run views use local data. There is no automatic sync. A Cloud maintainer can compare with the corresponding Cloud frontend directory using `python3 packages/ui/import-cloud.py /path/to/frontend --check`. Review every import diff before publication. No Cloud checkout is needed to build or run the workspace.

From the repository root with Node 24, run `npm ci --ignore-scripts`, `npm run build` and `npm test`. To exercise desktop and phone layouts using an installed Playwright and Chromium, run `node qualification/browser-shell.mjs` and `node qualification/browser-operations.mjs`. Set SAT_PLAYWRIGHT_MODULE to the local Playwright entry point and SAT_CHROME_PATH to the browser executable when using separate installations. These tests use disposable local workspaces and do not charge a provider account.
