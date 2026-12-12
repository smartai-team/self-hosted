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
