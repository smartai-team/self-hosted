# Private sessions on your computer

Use this optional launcher with either the hosted or self-hosted workspace. It runs on the computer where you install it, outside the workspace server. The workspace never receives the terminal, account, prompts or replies. There is no workspace sync, automatic billing fallback, agent delegation or scheduled access.

## Getting started

Use macOS or Linux, Node.js 22 or later, Python 3 and [the official Claude Code installation](https://code.claude.com/docs/en/setup). Use a private user account and a trusted shell. Run this once from the source checkout.

```sh
npm --prefix tools/local-session ci --ignore-scripts --omit=optional
```

Start a session from a folder you trust. Claude Code runs with your permissions in that folder. For a separate working directory, run the launcher using its absolute path from that directory. Avoid directories containing credentials or workspace databases.

```sh
node tools/local-session/start.mjs
```

Open the single-use local link in a trusted browser on the same computer. Don't share the link, forward the port, put it behind a proxy or run it on a workspace server. The link expires in three minutes. If you are signed out, choose **Sign in with the official client**. Follow the prompts in Terminal and Anthropic’s browser flow. You can also run `claude auth login` directly. Use **Check again** after signing in.

Choose **Open interactive client** to use the installed app in a local browser terminal. Verify your account, project trust, tools and billing method in the client before proceeding. It uses the configuration and environment of your shell, including any API key already configured there. The terminal can access your local files and run commands. Never give someone else control of the tab. **End session** or Ctrl+C closes the launcher. Idle sessions expire after 15 minutes. Closing does not sign you out of Claude Code or remove its local history. Use the official client to manage those.

## Optional API chat

If you already manage your own Anthropic API key in your shell, launch with `node tools/local-session/start.mjs --api`. Each API message incurs separate provider charges. The SDK uses the installed client in a temporary directory with no tools or saved session. Each message stands alone. A failed or interrupted request can still cost money. Check your provider's usage before resending. Subscription credentials are never selected for SDK messages.

## Development

Run `npm --prefix tools/local-session test`. Tests use simulated accounts and provider responses. Dependencies are installed locally, including [the terminal renderer](https://github.com/xtermjs/xterm.js) and [Anthropic's Agent SDK](https://code.claude.com/docs/en/agent-sdk/overview). Their respective licenses and [Anthropic's terms](https://code.claude.com/docs/en/legal-and-compliance) apply.
