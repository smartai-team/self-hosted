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

First launch asks you to choose **OpenClaw**, **Hermes Agent**, or **Smart AI Team Lightweight**. OpenClaw and Hermes have their own bundled gateway containers. Lightweight is a SAT harness that sends text and recent chat history directly to the OpenAI Responses API. It uses no shell tools or agent daemon. All three can use the same provider key.

Change the workspace choice under **Settings**. New chats, Builds, and Factory runs use the saved choice. Active runs finish on their original runtime unless you select **Restart on…** for a particular run and confirm. Restart sends the original brief to the newly saved runtime. A Factory repeats from its first step. An outstanding provider request may still finish and bill your account. Both attempts appear in history. Imagine calls the image provider directly. Recent runs preserve replies, HTML previews, images, and Factory results in the workspace volume.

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
