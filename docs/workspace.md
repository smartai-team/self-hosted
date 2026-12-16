# Self-hosted workspace guide

[Back to Smart AI Teams](../README.md) · [Installation](#install) · [Work and automations](#work-and-automations) · [Development](#development-and-qualification) · [Agent Computer](#agent-computer)

Run an owner-operated workspace for Chat, Build, Imagine, and Factories on your own server. You supply the server and a [provider API key](direct.md) or an eligible ChatGPT plan. Image generation requires an OpenAI API key. Model providers bill your account for usage.

See [Lightweight without gateways](direct.md) for a single-container install, model picker, project sandbox and OAuth setup. The following instructions cover the three-harness deployment.

## Install

### Local browser setup

For a fresh local installation, use [Quick start](../README.md#quick-start). The setup page listens only on the loopback interface and requires the private link printed by the installer. Keep that link private. It expires after 15 minutes. If setup expires before saving, run `python3 -I deploy/setup.py` in the same folder.

Select a provider before pasting its API key. Switching providers clears the key. Never paste subscription tokens. Setup reads model metadata from your provider or [key information](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-key) from OpenRouter. It sends no prompt. You still need permission and credit for the first chat. OpenRouter routes requests to upstream providers and its key check does not verify access to a specific model.

Each API-key choice sets the same initial model for Lightweight, OpenClaw and Hermes. Switching models later in Settings changes Lightweight only. Gateway models stay pinned to the installation choice. A custom OpenClaw policy is preserved. If it conflicts with the requested model, inspect it before retrying. Model access, tool support and usage charges depend on your account and runtime. The appearance switch defaults to **System** and follows your device. Choose **Light** or **Dark** to override it. **Open Chat** carries the choice into the workspace. Change it under **Settings → Appearance**.

The local `.env` file holds the provider key, local service credentials, a unique Compose project name and a salted password verifier. Protect this file and your Docker account. For this setup, sign in as **owner** with the password you chose, including where clients ask for an owner token. The verifier itself cannot sign you in. There is no hosted password reset. Preserve the project name when moving or restoring the installation to reconnect its volumes.

If Docker fails after saving, keep the file and choose **Retry startup**. After closing setup, check that your original local Docker context is active and run `python3 -I deploy/setup.py --resume` in the installation folder. This ignores shell overrides for credentials and project names. If the workspace takes longer than expected, check `docker compose ps` and revisit [Chat](http://127.0.0.1:3780/chat). Do not delete the volumes. An existing install can keep using its original credentials and Compose command.

### ChatGPT plan

For a fresh installation on this computer, choose **ChatGPT plan**, then **Start workspace**. Open Chat, authenticate as the local owner and choose **Continue with ChatGPT**. Authorize usage on OpenAI’s site, then pick an available model and save. This uses [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source/) for all three runtimes. Lightweight is selected initially. Switch to OpenClaw or Hermes in Settings and save the model you want. There is no Codex CLI session import or image generation through this connection.

The local workspace handles authorization. Each bundled gateway uses its own private connection to the workspace and receives no OpenAI access or refresh token. During a run, the gateway sends model requests, including relevant context and tool results, back to the workspace for forwarding to OpenAI. Disconnecting applies to all three runtimes. Earlier Lightweight-only preview installs retain their original services when resumed. The installer never overwrites an existing `.env`.

Eligible requests, including agent and scheduled work, can consume your plan or credits. [Manage usage](https://chatgpt.com/settings/usage) in ChatGPT. The connection binds to one account per installation. Go to **Settings** to reconnect that same account or disconnect it. Disconnect stops new plan requests. Existing provider work may finish. If remote revocation fails, disconnect the app in ChatGPT settings too.

This flow requires the local 127.0.0.1 URL and cookies. The workspace saves encrypted session data in its database. Protect the installation key in the private `.env` separately from volume backups. Keep the original key when restoring on the same host. Never share a configured volume or clone an account registration onto another host. Do not paste subscription credentials into an API key field. Use the official client for [Claude Code subscriptions](https://code.claude.com/docs/en/legal-and-compliance).

### Agent providers

When creating a new installation, expand **Connect more providers for agents**. Paste each additional key only in its own field. Setup checks one catalog model per additional provider (OpenRouter checks the key). Other models may require different permissions. For an existing full Compose installation, add the appropriate variables to your private `.env` and recreate the workspace service. The agent-only variables are `SAT_AGENT_OPENAI_API_KEY`, `SAT_AGENT_ANTHROPIC_API_KEY`, `SAT_AGENT_GEMINI_API_KEY`, `SAT_AGENT_MOONSHOT_API_KEY`, `SAT_AGENT_XAI_API_KEY`, `SAT_AGENT_ZAI_API_KEY` and `SAT_AGENT_OPENROUTER_API_KEY`. These keys stay in the workspace service. Each model choice identifies the workspace or additional key used. If you remove an additional key, SAT will never switch the assignment to a workspace key for the same model. Choose ChatGPT plan as the primary connection if you want to use both a subscription and additional API providers.

1. In **Agents**, create a role and select **Provider and model**. A specific selection runs through Lightweight and replies directly. Workspace default preserves the existing handoff to the main agent.
2. In **Chat**, use **Chat with** to send a fresh brief to a saved agent. Main chat memory and edit permissions do not carry over.
3. In **Workflows** or **Factories**, copy a saved role and model or select a model per step. Enter instructions for each step. A copy is independent of future edits to the agent. The workspace default handles Factory intake and evaluation.

Review choices before sharing sensitive data. The selected providers may receive the brief, instructions, shared guidance, tool results and prior steps. Each key can incur charges, including on scheduled runs. Stop a schedule before changing its provider assignments. Removing a key blocks the affected work. Disconnecting a plan stops plan requests, while independently authorized API keys remain active.

### Interactive client

Use **Start interactive session in Chat** from the completed installer, or run `python3 -I deploy/setup.py --claude-chat` in the checkout on your Mac or Linux computer. Start from a trusted private directory. Use the official installed Claude Code client and sign in directly with Anthropic. The helper fetches a pinned, hash-checked copy of [xterm.js](https://github.com/xtermjs/xterm.js/tree/5.5.0) from npm into memory for display.

Open [Chat](http://127.0.0.1:3780/chat) on the same computer. Expand **Interactive client**, open the panel and select **Pair**. Enter the code shown inside your own panel into the Terminal window you just started. Only approve sessions you initiated. If your installation uses another local port, set `SAT_PORT` to that port when running the command. Keep local port 3781 free. Never publish or tunnel the panel.

Pairing grants that browser interactive access with your local user permissions, including tools, local files and any commands you permit in the client. Review the client's current permission mode. The client runs in `workspace/` and is not sandboxed to that folder. Type directly in the client. The loopback helper relays keystrokes and screen output between your panel and the client. It keeps no transcript and sends no terminal data to the SAT workspace server. The official client may retain its own history. Use a shared file for a handoff. Choose **End session** or press Control-C in the launcher terminal when finished. The helper ends after a disconnect or idle timeout.

Use your own account and check billing before sending a prompt. The client uses its own sign-in and settings. By default the helper excludes shell credentials. To use an existing environment key, run `python3 -I deploy/setup.py --claude-chat --client-env ANTHROPIC_API_KEY`. Pass only variable names, never their values. For example, use `--client-env CLAUDE_CODE_USE_BEDROCK,AWS_PROFILE,AWS_REGION` for an existing Bedrock profile. Only selected, supported client variables are inherited. The same option works with `--claude`. For any custom environment you can run `cd workspace && claude` directly in a trusted terminal. If you offer Claude Code in a product or service, you must agree to [Anthropic’s Commercial Terms](https://www.anthropic.com/legal/commercial-terms) and follow its [integration conditions](https://code.claude.com/docs/en/legal-and-compliance), unless Anthropic agrees otherwise. Keep the official client unmodified and all native sign-in options available. Each user must authenticate and pay their provider directly. Publishing source code does not waive these conditions. Review the restrictions on competing services before distribution.

### Claude Code in Terminal

[Install Claude Code](https://code.claude.com/docs/en/setup) on this computer. To use SAT too, finish the browser installation before you open Claude Code. Expand **Interactive client** and choose **Open Claude Code in Terminal**. This closes the installer and discards any unsaved setup entries. Opening Claude Code alone does not create a workspace. You can also run `python3 -I deploy/setup.py --claude` later in the installation directory.

Sign in and give instructions directly in the interactive client. Only launch it in a directory you trust. The client runs under your local user account and handles its own permissions. SAT passes no prompt or subscription token. Ask Claude Code to save a file such as `brief.md` in its starting folder, then use `/file brief.md` in SAT Chat.

### Sharing local files

Save a file such as `brief.md` in `workspace/` and type `/file brief.md` in Chat. Keep the checkout inside a private parent directory. Setup creates a new `workspace/` directory with mode 0755 so the container can traverse its read-only mount. It preserves existing directory permissions. On Linux, make sure the installer user can write there and the container user can read the specific files you share. Files shared with an agent can be sent to that agent’s provider.

### Manual or remote installation

Install Docker Engine 25 or later, Compose 2.20.2 or later, and OpenSSL. Compose waits for both agent gateways to become ready on first startup. Run the following command from the repository root.

```sh
sh deploy/init-env.sh
```

Open the new `.env` in a local editor and set `OPENAI_API_KEY`. Keep this file private. Then start the workspace.

```sh
docker compose up --build -d
```

Open **http://127.0.0.1:3780** and sign in as **owner** using the generated `SAT_OWNER_TOKEN` in your local file. For a remote server, run `ssh -L 3780:127.0.0.1:3780 user@server` from your computer first. The default installation binds only to the server’s loopback interface. A reverse proxy for remote browsers must use HTTPS to protect the owner password.

## Choose a runtime

New workspaces start with **Smart AI Team Lightweight**. Set `SAT_LIGHTWEIGHT_MODEL` to choose a configured model. Otherwise OpenAI defaults to GPT-4.1 mini. With just one other configured provider, the first supported model from that provider is selected. If the requested model is unavailable, no key is configured or several non-OpenAI providers are available without a preference, choose a runtime in Settings. Existing settings survive upgrades, including a pending first choice. You can also select **OpenClaw** or **Hermes Agent**. OpenClaw and Hermes have their own bundled gateway containers. Lightweight is a SAT harness that uses direct provider APIs to read workspace context, call tools and continue the turn with their results. All three can use the same provider key.

Change the workspace choice under **Settings**. New chats, Builds, and Factory runs use the saved choice. Active runs finish on their original runtime unless you select **Restart on…** for a particular run and confirm. Restart sends the original brief to the newly saved runtime. A Factory repeats from its first step. An outstanding provider request may still finish and bill your account. Both attempts appear in history. Recent runs preserve replies, HTML previews, images, and Factory results in the workspace volume.

## Workspace tools in Chat

Place the files you want the agent to use in the `workspace/` directory beside `compose.yaml`. For example, put its identity and voice in `workspace/soul.md`, its working instructions in `workspace/agent.md`, and a project brief in `workspace/briefs/launch.md`. Compose mounts this directory read-only. Ensure its directories and shared files are readable by the container user (UID 1000). Keep credentials in the separate installation `.env`. The text used by the agent goes to your configured AI provider.

At the start of Chat, a new Build, or a Factory run, SAT loads the first 8,192 characters from each root instruction file. It recognizes `SOUL.md`, `AGENT.md`, and `AGENTS.md` regardless of case. The agent can list folders, read text files in pages, search for exact text, inspect SAT runs and their artifacts, and read Factory step receipts. Shared text files can be up to 1 MiB. Hidden paths and links are excluded.

To start a SAT action from Chat, enable **Allow edits** for that message. For example, ask “Read briefs/launch.md and start a Build for that landing page.” The child appears in Recent runs with its own ID. A chat can start one run of each type. A child uses the parent’s runtime choice and continues independently if the chat ends or restarts. Each tool round and provider-backed child can incur usage charges.

## Operation

Compose provisions one workspace for one trusted owner. Named volumes hold the workspace SQLite database and gateway state. `docker compose stop` stops all services. `docker compose up -d` starts them again. Back up all three volumes while stopped and protect the configuration secrets separately. Deleting the volumes deletes this installation’s data. An interrupted run is marked for attention after restart. Inspect its outcome before submitting a new request that could incur another charge.

The workspace supports a single owner and chat history, static HTML Builds, PNG images, custom step-by-step Factories and the work and automation features below. The hosted product has additional workflows. Billing and Cloud administration stay in the private Cloud repository.

## Build

Open **Build**, describe a static page and click **Run**. Open any completed version in **Version history** to branch from it. Each attempt has a version number and shows its parent. You can switch between versions without losing drafts in this tab. Save edits before refreshing or leaving the page.

- **Phone width** narrows the sandboxed preview to at most 390 pixels. The preview supports a subset of HTML and inline CSS. It omits navigation, scripts and external resources. It can look different from the full source.
- **Page source** lets you edit the saved HTML and **Save new version** locally, without a model call. Each version stores a complete copy of up to 200,000 characters. Downloads preserve the original code as plain text with an `.html.txt` extension. Review it before opening as HTML outside the sandbox. Keep secrets out of saved pages because workspace tools can read run results.
- **Revise with AI** sends the selected saved HTML and your change request to the current Lightweight model. Save any manual edits first. Provider fees apply. These revisions run without workspace tools or instruction files and cannot be restarted on another runtime. **Reuse original brief** starts a fresh draft.

Run `node qualification/browser-build.mjs` with Playwright installed to check this flow locally with simulated model responses.

## Imagine

In the self-hosted alpha, enable actions in Chat and try “Start Imagine with a square illustration of an orchard.” Imagine calls your image provider directly. Open **Recent runs** to view the PNG.

In hosted Imagine, you can start with a template, reuse cast members and products across scenes, and connect steps in graph editors to create images and videos.

## Work and automations

Open **Work & automations** from the workspace. Tasks and text artifacts live in the workspace database across engine switches. You can edit, delete, publish or unpublish a text artifact. Publishing makes its text readable without signing in via its public link. Builds and generated images retain their separate preview URLs.

Open **Workflows** or **Factories** to add, reorder and edit up to eight steps. Select a step to change its instructions. For the plain text editor, open **Work & automations** and enter one step per line using `step name | SAT role | instructions`. Start each role with a lowercase letter or digit. Use only lowercase letters, digits, underscores and hyphens, up to 64 characters. See the [launch email example](../README.md#try-a-workflow). A workflow passes the preceding result to the next step. A custom Factory uses the shared Factory executor, including intake, evaluation and owner review. An **Agent handoff** gives a named SAT role a separate provider session and a durable child run, then returns its answer to the parent. Roles run on the selected engine using the provisioned main agent. The parent and child keep the runtime selected at admission. These are local SAT handoffs. Remote A2A federation is outside this implementation.

A **Skill** runs the instructions from `workspace/skills/<name>/SKILL.md` (up to 8,192 characters). Each **Pulse** receives its instructions, the open task names and statuses, and recent run statuses. Saved operations can run immediately or on an interval in minutes. The schedule uses the definition and engine selected at the time it fires. Missed intervals coalesce into one run after downtime. SQLite records admission and advances the schedule in the same transaction. See Recent runs for results. A scheduled run uses your provider account.

In Chat, use `/file briefs/launch.md` or `/files .` to read the first page of a shared file or directory. For any runtime, enter `/run Saved operation name` or `/artifact Draft title` on the first line and the brief on the following lines. Enable chat actions for these commands. A draft artifact stays private until the owner publishes it. All three chat engines receive the same SAT tool definitions. Lightweight and OpenClaw use Responses function calls. The bundled Hermes server uses a turn-specific JSON request format that SAT validates before calling a tool. Model behavior varies. Check **Tool history**, **Recent runs** and the actual saved item before repeating a request.

With actions off, Chat can inspect shared files, saved work, schedules, runs and Factory steps. With actions on, try “Mark the launch checklist done”, “Save a draft called Launch brief”, “Start Imagine with a square illustration of an orchard”, or “Run my saved weekly review every 10080 minutes.” This setting applies to one chat message. A public text artifact and a new or changed recurring schedule require a second decision in the chat result. Only an authenticated owner can approve. Editing a published artifact requires the workspace editor. A schedule is an interval in minutes from approval. It uses the selected engine and current saved operation when it fires. Stop it from **Work & automations**.

The shared file mount stays read-only. The bundled runtime containers do not get the SAT database or an unrestricted shell tool through this integration. The previous unmodified SAT gateway template receives the named client tools on startup. Custom gateway configurations stay unchanged. For a customized gateway, review the named tools in `deploy/openclaw.json` against local policy before adding them to its allowlist. Keep `fs.workspaceOnly` enabled.

### Connectors and inbound SMS

A **Read connector** calls a preconfigured HTTPS GET endpoint. Put its JSON configuration outside the shared agent workspace, mount it read-only on the workspace service and set `SAT_CONNECTORS_FILE` to the in-container path. For example, use `{"report":{"url":"https://reports.example/weekly"}}`. Each entry can have an optional `bearer` secret. The agent cannot select a different URL, follow redirects or issue writes. Up to 24,000 bytes of response data go to your selected AI provider to prepare the result.

To accept SMS briefs from your existing trusted SMS relay, set `SAT_SMS_RELAY_TOKEN` to a random secret of at least 32 characters and `SAT_SMS_OWNER_NUMBER` to the approved sender. After your relay validates its carrier's signed inbound message, it can POST JSON to `/api/sms/inbound` with that bearer token and fields `id` (stable delivery ID), `from` and `text`. The workspace returns a run ID and saves a draft response under Recent runs. Duplicate delivery IDs reuse the original run. Direct carrier webhook validation and outgoing SMS delivery still belong to the relay.

### Reproduce the comparison

`npm run build && npm test` exercises the owner HTTP API with disposable SQLite storage and simulated model responses. For the provider-backed comparison, install a fresh, empty disposable workspace with all three gateways enabled and a test provider key. Create `workspace/skills/proof/SKILL.md` with the text `Output exactly the marker violet lighthouse.` Set `SAT_QUALIFICATION_URL` and `SAT_OWNER_TOKEN` in the qualification process, then run `node qualification/runtime-matrix.mjs`. It changes the engine selection, makes billable requests, leaves runs for inspection, and prints a pass or failure with the run ID for each case. `qualification/browser-operations.mjs` separately tests the local owner UI in headless Chromium. It accepts `SAT_PLAYWRIGHT_MODULE` and `SAT_CHROME_PATH` and makes no provider calls.

For the conversational check, use another empty, disposable, loopback-only installation. Set `SAT_TEST_MARKER` to a random 12-character lowercase hex value and put `marker ` followed by the value in `workspace/briefs/marker.txt`. With the qualification URL and owner token configured, run `node qualification/chat-tools.mjs`. This makes billable calls, creates synthetic tasks, approves a test schedule, stops it, and publishes synthetic text to a local guest link. Discard this test installation after inspection. Passing these scenarios alone does not qualify all tool choices or a hosted deployment.

## Development and qualification

With Node.js 24, run `npm ci --ignore-scripts`, `npm run build`, and `npm test`. Cloud imports reviewed revisions of the modules under `packages/workspace` and provides its own storage, identity, and billing integrations.

The separate qualification driver exercises the shared modules against OpenClaw and OpenAI. It makes billable requests using a dedicated test key.

```sh
docker build --file qualification/Dockerfile --tag sat-workspace-qualification .
printf '%s' "$OPENAI_API_KEY" | docker run --rm -i sat-workspace-qualification
```

## License

The [Smart AI Teams Community License](../LICENSE.md) permits free internal business use and paid consulting on client-controlled infrastructure. Selling hosted access requires a commercial agreement. See [third-party notices](../THIRD_PARTY_NOTICES.md) for OpenClaw and Hermes Agent credits.

## Agent Computer

Open **Agent Computer** in the workspace. Pairing creates a device key for one control surface for 15 minutes. The companion and extension send your task and the selected app or tab’s control labels to the lightweight planner using your workspace OpenAI key. The device shows the proposed press or field replacement before you apply it. In Chat, enable actions and ask the agent to hand a task to a paired Mac or browser. Click **Pick up chat task** on the device to load it. **Mark task finished** reports completion to the workspace. A handoff alone performs no input. Each proposed step makes a billable model request. Close the panel for manual control. **Disconnect** in the workspace revokes the pairing key. Restarting the workspace also ends its control sessions.

### Finding controls for a task

After entering or picking up one task, choose an optional search on the device. **Request next step** still requests a single proposal from the current view.

- In Chrome, **Find a control** lets the planner look farther down the active page. The extension can scroll down by 80% of the viewport up to three times within 90 seconds and share each view’s control labels for up to four billable proposals total. Each scroll requires a current pairing and the same visible tab, document, URL and scroll position. A detected private form blocks the search. Scrolling can load more content on the site. Nested scroll areas and other pages require manual navigation.
- On Mac, **Wait for controls** checks the selected app’s focused window locally up to four times. Two matching sets of controls trigger one billable proposal. A different window, changed title or detected secure field stops the search before sharing. This mode never takes screenshots.

Both searches pause for your review before any press or field replacement. **Stop waiting** ends the search. It cannot undo a scroll already dispatched or a model request already sent.

### Reviewing a sequence

For accessible controls, **Apply action** sends one input. **Apply and request next step** also shares the updated control labels and up to eight recent action summaries for one more billable proposal. You review every new action. Continuation stays in the same browser document and URL or the same Mac window and title. After navigation, check the destination and request a fresh step. For private forms, take over manually. Window images always require a separate preview and sharing decision.

Approvals expire within 90 seconds. **Discard** clears a proposal. **Stop waiting** ignores late responses. It cannot undo input or cancel model charges already incurred. The device shows actions sent, so check the app for the actual result. Use **Refresh status** in the workspace to check task pickup, expiry and remaining requests out of 30 per pairing.

### Mac desktop

Build the native companion on a Mac with Xcode installed.

```sh
sh clients/macos/build.sh "$HOME/Applications"
open "$HOME/Applications/SAT Agent Computer.app"
```

The desktop client’s **Agent Computer** sidebar button opens the companion once macOS has registered it. Choose **Mac desktop companion** in the self-hosted workspace, then enter its address and pairing key in the companion. Choose a running application, grant the companion Accessibility in macOS System Settings, and enter a task. You can press accessible buttons and replace editable fields. The companion rechecks the window and control before acting. For custom-drawn controls, use **List windows**, select the exact window, and choose **Preview locally**. macOS requires Screen Recording permission for this capture. **Share preview and request click** sends the displayed JPEG to your paired workspace’s AI provider. **Apply marked click** is a separate approval. The companion checks the window identity, foreground app, dimensions, and the pixels around the point again before delivering the click. A changed or covered target requires a fresh preview. Protected windows may prevent capture. The source build is locally signed. Set `SAT_SIGN_IDENTITY` to use your own stable signing identity. Changing signing identity can require granting Accessibility again.

### Connected Chrome

In the Chrome browser you want to control, go to `chrome://extensions`, enable Developer mode, click **Load unpacked**, and select `clients/chrome`. Pair **SAT browser extension** in the workspace. Open the desired website, click the extension, connect to the workspace address, and request a step. Only the active website tab participates. The extension can press visible links and buttons and set editable fields in the main document. Closing it discards any pending proposal. For sign-in, interact directly with the site.

### Isolated workspace Chromium desktop

The optional Compose overlay adds Chromium, a password-protected noVNC viewer and a public-web proxy. Chromium runs on a separate internal Docker network with a disposable browser profile. The broker forwards device-token planner requests. The computer has no host workspace mount or provider credentials. This requires a Linux Docker engine supporting unprivileged user namespaces and a working Chromium sandbox.

Add a random eight-character VNC viewer password to the installation's private `.env` as `SAT_VIEW_PASSWORD`. Start the optional services with Compose.

```sh
docker compose -f compose.yaml -f compose.computer.yaml up -d --build
```

Select **Workspace Chromium desktop** in Agent Computer, create a pairing, and open the viewer. For a remote server also forward the viewer port, for example `ssh -L 6080:127.0.0.1:6080 user@server`. The viewer binds to loopback (port 6080 by default). Inside Chromium, visit a website and press **Ctrl+Shift+Y** to open the bundled extension. Enter the **workspace address shown for this surface**, normally `http://127.0.0.1:3781`, and paste the pairing key. Take over directly in the viewer between steps, and request another step to hand the task back. Removing the computer container removes its browser profile.
