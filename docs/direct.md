# Lightweight, code execution and connectors

## Start without either gateway

The [browser installer](../README.md#quick-start) offers a [ChatGPT plan connection](workspace.md#chatgpt-plan) with all three runtimes. To run Lightweight alone with an API key or configure multiple keys manually, run `sh deploy/init-env.sh` once in a fresh checkout. Protect the generated .env. Add at least one provider key from the table, then run the following command.

```sh
docker compose -f compose.lightweight.yaml up --build -d
```

Visit http://127.0.0.1:3780, use the **owner** login and your SAT_OWNER_TOKEN, and open Chat. New installations start with Lightweight when a model is configured. Use Settings to change the model. Only the workspace container is required. Use the same Compose file for stop and restart. The regular compose.yaml starts all three harnesses. The manual defaults use OpenAI. The browser installer configures the bundled gateways for your selected API provider.

| Chat provider | Operator setting | Interface |
| --- | --- | --- |
| OpenAI | OPENAI_API_KEY | Responses |
| Anthropic | ANTHROPIC_API_KEY | Messages |
| Google | GEMINI_API_KEY | Gemini Chat Completions compatibility |
| xAI | XAI_API_KEY | Chat Completions |
| Moonshot | MOONSHOT_API_KEY | Chat Completions |
| Z.ai | ZAI_API_KEY | Chat Completions |
| OpenRouter | OPENROUTER_API_KEY | Chat Completions via upstream providers |

The [model list](../packages/workspace/runtime/chat-models.json) includes direct and OpenRouter models. OpenAI also supports its legacy default. For an OpenRouter model, keep both prefixes in the selection, for example `openrouter/google/gemini-2.5-flash`. A configured key enables selection. Verify model entitlement, region, tool calling and vision with your provider before relying on a specific model. No fallback sends failed requests to another provider. Image generation still needs OPENAI_API_KEY. An existing pre-picker workspace should save a model in Settings before using Lightweight.

New runs and recurring jobs use the saved selection. Running tasks and their children keep the model captured at admission. Lightweight chat history is filtered by runtime and model. Workspace guidance, referenced files, tool outputs and any project content an agent reads go to the selected provider. Changing providers can therefore share workspace data with another company. Paired computer sessions retain their original planning model until paired again.

## Work with code

In Chat enable **Allow code and project files** for one message. For example, try “Save a Python function in totals.py, test it on 4, 8 and 16, then report the exit code.” Review saved text under **Project files and memory**. For shared notes, ask the agent to save or consult a named file under memory/. Notes are retrieved on request. Use the file editor to inspect, replace or delete notes. File changes require the current revision.

- The SAT tools run code in disposable processes. Python 3.11 and QuickJS run as WebAssembly. The virtual shell supports pipelines and selected commands. No package manager, external network, host shell, Docker socket or provider keys are provided to user programs. QuickJS has no Node API.
- The sandbox gets only project files named in the tool call. Python can read /project and import local modules. The virtual shell starts at /project. Temporary writes are discarded. Use sat_save_file to persist a text result. The original owner workspace stays read-only.
- Each call is limited to eight seconds, 32 input files, 256,000 bytes of input and 16,000 characters per output stream. One execution runs at a time in each workspace process. The project holds up to 100 files, each up to 64,000 characters.
- Use [offline packages](packages.md) to install reviewed Python packages and JavaScript ES modules, including pinned dependencies. The examples include a ready-to-mount library. QuickJS diagnostics on stderr count as a failed run.
- This preview is for one trusted owner. Use separate machines or equivalent isolation for unrelated customers. The worker shares the workspace container's resource limits. Keep your model keys, account tokens and private configuration outside project files and the shared workspace mount.

### Edit a project and preview it in Build

Enable **Allow code and project files** for a single Chat message or new Build. This allows the model to inspect and change saved project files. Changes persist even if a later step fails. Keep sensitive material out of the project. Child runs and AI revisions of a saved preview do not inherit access.

Try “Update the heading in index.html and its style in site.css, verify both files and preview the result.” Build combines one HTML file with up to eight ordered stylesheets and saves a static snapshot. Include a closing head tag for stylesheet insertion. The existing preview sandbox strips scripts and navigation. Editing that snapshot creates a new page version, leaving the project files unchanged.

- `sat_search_project` finds literal text and returns the first match per line. `sat_read_lines` uses inclusive, one-based ranges.
- `sat_apply_patch` edits up to 12 paths in one transaction. Each replacement needs one exact match in the original revision. A stale revision, overlapping edits or ambiguous match cancels the entire patch.
- `sat_verify_project` tests the named revisions in the disposable sandbox. Check the exit code and diagnostics. A false `current` flag means a file changed during testing.
- `sat_prepare_preview` selects the HTML and CSS revisions for a Build. If a selected revision changes before completion, the run needs attention.

### Test a private form

Ask Build for a waitlist or intake form. For an existing page, choose **Add private form**, review the template in **Page source** and **Save new version**. This local edit uses no model call. The authenticated workspace renders the form under the isolated preview. Add sample entries, reload, then edit or delete a record. No public submission endpoint is created. The generated page cannot read or write the records.

Build recognizes one HTML comment like this example.

```html
<!-- SAT_FORM {"title":"Waitlist","fields":[
  {"label":"Name","type":"text","required":true},
  {"label":"Email","type":"email","required":true}
]} -->
```

Use 1–8 unique field labels and the types `text`, `textarea`, `email`, `date` or `number`. The first valid schema on a branch fixes the fields and collection for later revisions, including revisions that omit the comment. Start a separate Build for different fields. Changing a record affects every version using the collection.

SQLite keeps up to 500 active entries per collection with up to 500 characters per value. After deletion the service retains an ID and revision to prevent duplicate requests from restoring a record. Build keeps record values out of generation and revision requests and source downloads. Screen sharing can still expose visible records. Use sample data only. Keep credentials outside the project.

## Connect your own OAuth application

Use an HTTPS reverse proxy with a fixed public hostname. Forward the exact Host header, protect the owner login and omit query strings, credentials and cookies from access logs. The authorization flow requires an ordinary browser on the configured public origin. Provider sign-in may be blocked in an embedded app browser.

1. Register a web application with the provider. For Drive, set the exact redirect URI to https://your-host.example/oauth/callback/google-drive. Replace the host with yours. For other connectors use their catalog ID as the last segment.
2. Set SAT_PUBLIC_ORIGIN to your HTTPS origin without a trailing slash. Generate a unique encryption key using `openssl rand -hex 32` and keep it in SAT_OAUTH_KEY. Back it up separately from the database. Set SAT_OAUTH_FILE=/run/sat/oauth.json.
3. Keep the following JSON file outside the checkout. Restrict permissions to the operator and the workspace service user. Replace the two placeholders.

```json
{
  "google-drive": {
    "clientId": "YOUR_REGISTERED_WEB_CLIENT_ID",
    "clientSecret": "YOUR_REGISTERED_WEB_CLIENT_SECRET"
  }
}
```

4. Add a private override alongside your deployment configuration. Adjust the source path and grant the container user (UID 1000) read access.

```yaml
services:
  workspace:
    volumes:
      - /absolute/private/oauth.json:/run/sat/oauth.json:ro
```

5. Start with `docker compose -f compose.lightweight.yaml -f /absolute/private/override.yaml up -d`. Open **Connectors**, select **Connect**, review the requested scopes and return to SAT. Choose **Use**, save the read operation and run it with a brief. The result goes to the model provider. Disconnect removes the local grant. Also revoke the app at the provider.

| Built-in ID | Read operation |
| --- | --- |
| google-drive | List file metadata |
| gmail | List labels |
| gcal | List calendars |
| github | Read the signed-in user profile |

The 131-entry directory is for discovery. Other entries require an operator-configured HTTPS GET endpoint or a compatible OAuth client. For OAuth provide clientId, clientSecret, authorize, token, scope and url. Use only verified provider endpoints and restrict scopes to the read operation. The client uses authorization code with PKCE S256, a client secret in the token request body, JSON bearer token responses and optional refresh tokens. Changing endpoints requires reconnecting. Write actions, arbitrary provider APIs and Cloud-managed credentials are outside this integration.

## Verification

Run `npm ci --ignore-scripts`, `npm run build`, then `npm test`. With Playwright and Chromium installed run `node qualification/browser-direct.mjs`. The test simulates Claude, runs real Python locally, verifies permission reset and reloads a saved note. Provider and OAuth fixture tests are separate from live account verification.
