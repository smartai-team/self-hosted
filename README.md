# Smart AI Teams self-hosted edition

Run an owner-operated workspace for Chat, Build, Imagine, and Factories on your own server. You supply the server and an OpenAI API key with access to the text and image models. Model providers bill your account for usage.

## Install

Install Docker Engine 25 or later, Compose 2.20.2 or later, and OpenSSL. Compose waits for both agent gateways to become ready on first startup. From this checkout run:

```sh
sh deploy/init-env.sh
```

Open the new `.env` in a local editor and set `OPENAI_API_KEY`. Keep this file private. Then start the workspace:

```sh
docker compose up --build -d
```

Open **http://127.0.0.1:3780** and sign in as **owner** using the generated `SAT_OWNER_TOKEN` in your local file. For a remote server, run `ssh -L 3780:127.0.0.1:3780 user@server` from your computer first. The default installation binds only to the server’s loopback interface. A reverse proxy for remote browsers must use HTTPS to protect the owner password.

## Choose a runtime

First launch asks you to choose **OpenClaw**, **Hermes Agent**, or **Smart AI Team Lightweight**. OpenClaw and Hermes have their own bundled gateway containers. Lightweight is a SAT harness that uses the OpenAI Responses API to read workspace context, call tools and continue the turn with their results. All three can use the same provider key.

Change the workspace choice under **Settings**. New chats, Builds, and Factory runs use the saved choice. Active runs finish on their original runtime unless you select **Restart on…** for a particular run and confirm. Restart sends the original brief to the newly saved runtime. A Factory repeats from its first step. An outstanding provider request may still finish and bill your account. Both attempts appear in history. Imagine calls the image provider directly. Recent runs preserve replies, HTML previews, images, and Factory results in the workspace volume.

## Lightweight agent workspace and tools

Place the files you want the agent to use in the `workspace/` directory beside `compose.yaml`. For example, put its identity and voice in `workspace/soul.md`, its working instructions in `workspace/agent.md`, and a project brief in `workspace/briefs/launch.md`. Compose mounts this directory read-only. Ensure its directories and shared files are readable by the container user (UID 1000). Keep credentials in the separate installation `.env`. The text used by the agent goes to your configured AI provider.

At the start of a lightweight Chat, Build, or Factory run, the harness loads the first 8,192 characters from each root instruction file. It recognizes `SOUL.md`, `AGENT.md`, and `AGENTS.md` regardless of case. The agent can list folders, read text files in pages, search for exact text, inspect SAT runs and their artifacts, and read Factory step receipts. Shared text files can be up to 1 MiB. Hidden paths and links are excluded.

To start a SAT action from Chat, enable **Allow this chat to start Builds, images, and Factories using my AI key** for that message. For example, ask “Read briefs/launch.md and start a Build for that landing page.” The child appears in Recent runs with its own ID. A chat can start one run of each type. A child uses the parent’s runtime choice and continues independently if the chat ends or restarts. Each tool round and provider-backed child can incur usage charges.

## Operation

Compose provisions one workspace for one trusted owner. Named volumes hold the workspace SQLite database and gateway state. `docker compose stop` stops all services. `docker compose up -d` starts them again. Back up all three volumes while stopped and protect the configuration secrets separately. Deleting the volumes deletes this installation’s data. An interrupted run is marked for attention after restart. Inspect its outcome before submitting a new request that could incur another charge.

The included workspace supports a single chat history, static HTML Builds, PNG images, and an on-demand draft-and-review Factory. The hosted product has additional workflows. Billing and Cloud administration stay in the private Cloud repository.

## Development and qualification

With Node.js 24, run `npm ci --ignore-scripts`, `npm run build`, and `npm test`. Cloud imports reviewed revisions of the modules under `packages/workspace` and provides its own storage, identity, and billing integrations.

The separate qualification driver exercises the shared modules against OpenClaw and OpenAI. It makes billable requests using a dedicated test key:

```sh
docker build --file qualification/Dockerfile --tag sat-workspace-qualification .
printf '%s' "$OPENAI_API_KEY" | docker run --rm -i sat-workspace-qualification
```

## License

The [Smart AI Teams Community License](LICENSE.md) permits free internal business use and paid consulting on client-controlled infrastructure. Selling hosted access requires a commercial agreement. See [third-party notices](THIRD_PARTY_NOTICES.md) for OpenClaw and Hermes Agent credits.

## Agent Computer

Open **Agent Computer** in the workspace. Pairing creates a device key for one control surface for 15 minutes. The companion and extension send your task and the selected app or tab’s control labels to the lightweight planner using your workspace OpenAI key. The device shows the proposed press or field replacement before you apply it. In Lightweight chat, ask the agent to hand a task to a paired Mac or browser. Click **Pick up chat task** on the device to load it. **Mark task finished** reports completion to the workspace. A handoff alone performs no input. Each proposed step makes a billable model request. Close the panel for manual control. **Disconnect** in the workspace revokes the pairing key. Restarting the workspace also ends its control sessions.

### Mac desktop

Build the native companion on a Mac with Xcode installed:

```sh
sh clients/macos/build.sh "$HOME/Applications"
open "$HOME/Applications/SAT Agent Computer.app"
```

The desktop client’s **Agent Computer** sidebar button opens the companion once macOS has registered it. Choose **Mac desktop companion** in the self-hosted workspace, then enter its address and pairing key in the companion. Choose a running application, grant the companion Accessibility in macOS System Settings, and enter a task. You can press accessible buttons and replace editable fields. The companion rechecks the window and control before acting. For custom-drawn controls, use **List windows**, select the exact window, and choose **Preview locally**. macOS requires Screen Recording permission for this capture. **Share preview and request click** sends the displayed JPEG to your paired workspace’s AI provider. **Apply marked click** is a separate approval. The companion checks the window identity, foreground app, dimensions, and the pixels around the point again before delivering the click. A changed or covered target requires a fresh preview. Protected windows may prevent capture. The source build is locally signed; set `SAT_SIGN_IDENTITY` to use your own stable signing identity. Changing signing identity can require granting Accessibility again.

### Connected Chrome

In the Chrome browser you want to control, go to `chrome://extensions`, enable Developer mode, click **Load unpacked**, and select `clients/chrome`. Pair **SAT browser extension** in the workspace. Open the desired website, click the extension, connect to the workspace address, and request a step. Only the active website tab participates. The extension can press visible links and buttons and set editable fields in the main document. Closing it discards any pending proposal. For sign-in, interact directly with the site.

### Isolated workspace Chromium desktop

The optional Compose overlay adds Chromium, a password-protected noVNC viewer and a public-web proxy. Chromium runs on a separate internal Docker network with a disposable browser profile. The broker forwards device-token planner requests. The computer has no host workspace mount or provider credentials. This requires a Linux Docker engine supporting unprivileged user namespaces and a working Chromium sandbox.

Add a random eight-character VNC viewer password to the installation's private `.env` as `SAT_VIEW_PASSWORD`. Then run:

```sh
docker compose -f compose.yaml -f compose.computer.yaml up -d --build
```

Select **Workspace Chromium desktop** in Agent Computer, create a pairing, and open the viewer. For a remote server also forward the viewer port, for example `ssh -L 6080:127.0.0.1:6080 user@server`. The viewer binds to loopback (port 6080 by default). Inside Chromium, visit a website and press **Ctrl+Shift+Y** to open the bundled extension. Enter the **workspace address shown for this surface**, normally `http://127.0.0.1:3781`, and paste the pairing key. Take over directly in the viewer between steps, and request another step to hand the task back. Removing the computer container removes its browser profile.
