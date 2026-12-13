# Check a direct model

Use a test key in your environment and build with Node 24 and `npm ci && npm run build`.
Run `node qualification/direct-live.mjs` to check configuration without inference.
To check a single model against its provider, run the following command.

```sh
node qualification/direct-live.mjs --live openai/gpt-6-luna
```

This can incur provider charges. Without a model argument, live mode attempts every configured model. Each test allows at most two requests with a 512-token output limit per request. Passing means a model used the file tool once, returned a random marker and the test saved and read back that result in a disposable database. It does not qualify the HTTP server, billing, or other tools. A missing key or an unconfirmed result fails the live command. A 404 can indicate model or endpoint availability for this account. There is no automatic fallback.

For a separate live editing and memory check, run `node qualification/live-project.mjs --live` with OPENAI_API_KEY configured. This permits up to twelve requests with a 768-token output limit per request. The disposable fixture edits a Python file, checks the verification receipt and tests a proposed change to private memory before and after simulated owner approval. The provider receives synthetic data. Never attach real customer files to either test.
