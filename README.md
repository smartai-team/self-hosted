![Smart AI Teams • Self-hosted edition • Your agents. Your server.](docs/images/smart-ai-teams.png)

<p align="center">
  <a href="#quick-start"><strong>Quick start</strong></a> &nbsp; · &nbsp;
  <a href="#try-a-workflow">Example workflow</a> &nbsp; · &nbsp;
  <a href="docs/workspace.md">Workspace guide</a> &nbsp; · &nbsp;
  <a href="clients/apple">Mac and iOS source</a> &nbsp; · &nbsp;
  <a href="https://smartaiteam.com/">Smart AI Teams Cloud ↗</a>
</p>

This is a self-hosted workspace for **Smart AI Teams**.

Smart AI Teams is a self-hosted, runtime-agnostic operating system for always-on AI teams and personal agents. AI agents have their own roles and access levels, share files, hand off tasks, manage projects, and run recurring workflows in a place where they are not dependent on one platform. Switch models, generate PNG images and run multi-agent factories in one workspace.

Choose **Smart AI Team Lightweight**, **OpenClaw**, or **Hermes Agent**. Switch runtimes in Settings and keep your tasks, drafts, and run history.

![The planner, writer, and editor draft an email. A CRM agent loads the draft, an evaluator runs checks, and a delivery agent waits if human approval is required or delivers the email otherwise.](docs/images/workflow.png)

The [quick example](#try-a-workflow) ends with the editor’s draft. The last three agents illustrate how you could extend it with your own CRM, evaluations, and email delivery rules.

## Run Lightweight on its own

Use the [single-container setup](docs/direct.md) to choose an AI provider and run Python, JavaScript or virtual shell commands without starting either agent gateway. Includes project files, [opt-in chat memory](docs/chat-memory.md) and a connector directory with customer-managed OAuth.

## Quick start

For a fresh local install on macOS or Linux, start Docker first. You’ll need Git, Python 3.10+ with OpenSSL, Docker Engine 25+, Compose 2.20.2+ and either a [provider API key](docs/direct.md) or an eligible ChatGPT plan. Use a private folder outside cloud sync.

```sh
git clone https://github.com/smartai-team/smartai-self-hosted.git && cd smartai-self-hosted && python3 -I deploy/setup.py
```

1. **Create a password.** The installer opens a private page on your computer. If it doesn’t open automatically, use the temporary link in Terminal.
2. **Choose a provider and model.** Use OpenAI, Anthropic (Claude), Google (Gemini), Moonshot (Kimi), xAI (Grok), Z.ai or OpenRouter. Paste that provider’s API key and choose **Test connection and start**. Setup checks metadata without sending a prompt. Keep Terminal open during installation.
3. **Open Chat.** Sign in as `owner` with the password you created. Lightweight starts with your selected model. Your provider may charge for messages.

All seven API-key choices configure Lightweight, OpenClaw and Hermes. Switch runtimes in Settings. Image generation still requires an OpenAI key with image access.

**Using a ChatGPT plan instead?** Choose **ChatGPT plan** in step 2 and select **Start workspace**. Open Chat, sign in as the owner, then choose **Continue with ChatGPT**. Pick a model and save. This local [plan connection](docs/workspace.md#chatgpt-plan) starts with Lightweight. Switch to OpenClaw or Hermes in Settings using the same sign-in. Eligible usage can consume plan credits.

**Want different providers for your agents?** Expand **Connect more providers for agents** during setup. In Agents, choose a provider and model for each role. In Chat, select a saved agent. Workflows and Factories also support [per-step choices](docs/workspace.md#agent-providers).

**Interactive sessions.** To use your installed Claude Code client from the browser, follow the [local launcher instructions](tools/local-session/README.md). Sign in with Anthropic on your own computer. This optional session is separate from the workspace runtime.

**Using Claude for workspace agents?** Choose Anthropic and enter an API key. API usage is billed separately from a Claude subscription.

Bookmark the **Open Chat** link. Setup uses `http://127.0.0.1:3780/chat` by default and saves another local port if 3780 is busy. Keep your password in a password manager and protect the local `.env` file. The installer won’t replace an existing one.

[Manual installation, existing credentials and recovery](docs/workspace.md#install) · [Single-container setup and other providers](docs/direct.md)

> [!NOTE]
> Self-hosting is free for personal and internal business use. You pay for your server and model usage. Your workspace stores history locally and sends relevant prompts and file contents to your AI provider.

## Choose your client

Use your web browser or [build the Mac, iPhone and iPad apps](clients/apple). Choose Cloud sign-in or **Open self-hosted workspace**. On your phone you’ll need the HTTPS address of your server. The Apple apps show the self-hosted web workspace in an isolated WebKit view.

**Preview scope.** This single-owner edition shares Cloud’s design system, controls, navigation artwork and board columns. You can drag tasks between columns, arrange Factory steps, preview generated pages and browse generated images. Chat history is organized by runs. Cloud’s team editor, collaborative chat, project IDE, media canvas and managed OAuth remain separate. The self-hosted directory lists available setup options for each service. [See what is shared and how to verify it](packages/ui).

## Try a workflow

Turn a few facts into a launch email. Each role receives the previous step’s work, and you can reuse the workflow with a different brief.

In **Work & automations**, select **Workflow**, name it **Launch email**, paste these steps, and click **Save**. Keep the role names lowercase.

```text
Outline | planner | Pick three facts from the brief.
Draft | writer | Turn the facts into a launch email.
Polish | editor | Cut the email to 80 words.
```

Open **Chat** and enable **Allow edits** for this message. Paste the following into **Message** and click **Run**.

```text
/run Launch email
Orchard opens Saturday at 10 am. The first 50 visitors get a free apple tree. Invite readers to stop by.
```

Open the **Workflow** entry in **Recent runs** to review the draft. The example stops there. No email is sent.

## What can your team do?

| Feature | Try it |
| --- | --- |
| [Chat](docs/workspace.md#workspace-tools-in-chat) | Search a project brief, update a task, or ask what happened in a Factory run. |
| [Build](docs/workspace.md#choose-a-runtime) | Turn a launch brief into a static HTML page and preview it in Recent runs. |
| [Imagine](docs/workspace.md#imagine) | In hosted Imagine, create images and videos from templates, reuse cast members and products across scenes, and connect steps in graph editors. The self-hosted alpha includes PNG generation only. |
| [Workflow](#try-a-workflow) | Pass a launch brief from a planner to a writer, then hand the draft to an editor. |
| [Factories](docs/workspace.md#work-and-automations) | Build a multi-agent state machine that moves work through intake, evaluation, and owner review. |
| [Skills](docs/workspace.md#work-and-automations) | Save your editorial checklist in `SKILL.md` and reuse it on each draft. |
| [Pulses](docs/workspace.md#work-and-automations) | Check open tasks and recent runs for work that needs your attention. |
| [Schedule](docs/workspace.md#work-and-automations) | Run a saved Pulse every 60 minutes and review the results in Recent runs. |
| [Artifacts](docs/workspace.md#work-and-automations) | Keep a draft private, edit it, then publish a public link when it’s ready. |
| [Connectors](docs/workspace.md#connectors-and-inbound-sms) | Read a report from an approved HTTPS endpoint. |
| [SMS](docs/workspace.md#connectors-and-inbound-sms) | Send a brief to your workspace by text through your SMS relay. |
| [Agent Computer](docs/workspace.md#agent-computer) | Pair a Mac, Chrome tab, or isolated Chromium desktop and review each proposed action. |

## Make it yours

- **Give agents context.** Put their voice in `workspace/soul.md`, instructions in `workspace/agent.md`, and project files in `workspace/briefs/`. The shared folder is read-only for agents.
- **Switch runtimes.** New chats, Builds, and Factories use your saved choice. Active runs keep their original runtime unless you [restart them](docs/workspace.md#choose-a-runtime).
- **Develop locally.** See the [Node.js setup and tests](docs/workspace.md#development-and-qualification) and [runtime comparison guide](docs/workspace.md#reproduce-the-comparison).

## License and credits

This edition is source-available under the [Smart AI Teams Community License](LICENSE.md). You can use it internally at your business and charge for setup on client-controlled infrastructure. Providing hosted access to others or offering a white-label service requires a separate commercial agreement.

Thanks to the teams behind **OpenClaw** and **Hermes Agent**. See [third-party notices](THIRD_PARTY_NOTICES.md) for credits and licenses.
