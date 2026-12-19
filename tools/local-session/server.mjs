import { createServer } from "node:http";
import { randomBytes, randomInt } from "node:crypto";
import { readFileSync } from "node:fs";
import { performance } from "node:perf_hooks";

const files = new Map([
  ["/", ["text/html; charset=utf-8", "index.html"]],
  ["/view.js", ["text/javascript", "view.js"]],
  ["/style.css", ["text/css", "style.css"]],
  ["/xterm.js", ["text/javascript", "node_modules/@xterm/xterm/lib/xterm.js"]],
  ["/xterm.css", ["text/css", "node_modules/@xterm/xterm/css/xterm.css"]],
  ["/license", ["text/plain", "node_modules/@xterm/xterm/LICENSE"]],
].map(([path, [type, name]]) => [path, [type, readFileSync(new URL(name, import.meta.url))]]));

export function createPanel(client, {disconnectMs = 30000, shutdownMs = 3000} = {}) {
  const pairing = new AbortController();
  let activeRequest, challenge, contact = Infinity, closing;
  const initial = randomBytes(32).toString("hex");
  let session, origin, busy = false, closed = false, child, abort, sequence = 0;
  let deadline = performance.now() + 180000;
  const reset = () => { deadline = performance.now() + 900000; };
  const close = () => {
    if (closed) return closing;
    closed = true;
    clearInterval(timer);
    pairing.abort();
    abort?.abort();
    server.close();
    closing = (async () => {
      if (activeRequest) {
        // The SDK may still be releasing its process and private directory.
        // Aborting is only a request, not confirmation of shutdown.
        return new Promise(resolve => {
          const timer = setTimeout(() => resolve(false), shutdownMs);
          activeRequest.then(ok => { clearTimeout(timer); resolve(ok); });
        });
      }
      const running = child;
      if (!running || running.exitCode != null || running.signalCode != null) return true;
      return new Promise(resolve => {
        const grace = setTimeout(() => resolve(false), 3000);
        running.once("exit", () => { clearTimeout(grace); resolve(true); });
        running.kill();
      });
    })();
    return closing;
  };
  const timer = setInterval(() => {
    if (performance.now() >= Math.min(deadline, contact)) void close();
  }, Math.min(1000, disconnectMs));
  timer.unref();
  async function serve(req, res) {
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'");
    res.setHeader("Referrer-Policy", "no-referrer");
    res.setHeader("Cross-Origin-Opener-Policy", "same-origin");
    res.setHeader("X-Content-Type-Options", "nosniff");
    const reply = (code, body = "", type = "text/plain") => {
      res.writeHead(code, {"Content-Type": type});
      res.end(body);
    };
    const fail = () => reply(403);
    if (closed || !origin || performance.now() >= deadline || req.headers.host !== origin.slice(7)) return fail();
    if (req.method === "GET" && files.has(req.url)) {
      const [type, data] = files.get(req.url);
      return reply(200, data, type);
    }
    const length = Number(req.headers["content-length"]);
    if (req.method !== "POST" || req.headers.origin !== origin ||
        req.headers["sec-fetch-site"] !== "same-origin" || req.headers["content-type"] !== "application/octet-stream" ||
        !Number.isSafeInteger(length) || length < 0 || length > 16384 || req.headers["transfer-encoding"] ||
        req.headers["x-session"] !== (session || initial)) return fail();
    if (!session) {
      if (req.url === "/pair" && !length && !challenge) {
        challenge = String(randomInt(100000,1000000));
        return reply(200, challenge);
      }
      if (req.url !== "/confirm" || length || !challenge || busy) return fail();
      busy = true;
      const accepted = await client.confirm(challenge, pairing.signal).catch(() => false);
      busy = false;
      if (!accepted || closed || res.destroyed || performance.now() >= deadline) {
        void close();
        return fail();
      }
      session = randomBytes(32).toString("hex");
      reset();
      return reply(200, JSON.stringify({session, api: client.api, provider: client.provider}));
    }
    if (req.url === "/end") return reply(await close() ? 204 : 503);
    if (busy) return reply(409);
    busy = true;
    try {
      const parts = [];
      for await (const part of req) parts.push(part);
      const body = Buffer.concat(parts);
      if (body.length !== length || closed || performance.now() >= deadline) return fail();
      if (req.url !== "/screen" || length) reset();
      if (req.url === "/status" && !child) return reply(200, JSON.stringify(await client.status()));
      if (req.url === "/login" && !child) {
        const attempt = client.login();
        child = attempt.child;
        try { await attempt.done; } finally { child = null; }
        return reply(200, JSON.stringify(await client.status()));
      }
      if (req.url === "/terminal" && !child) {
        // The installed client owns first sign-in and all native provider choices.
        contact = performance.now() + disconnectMs;
        child = client.terminal();
        child.once("exit", close);
        child.once("error", close);
        child.stdin.on("error", close);
        child.stdio[3].on("error", close);
        return reply(204);
      }
      if (req.url === "/screen" && child?.stdio[3]) {
        if (req.headers["x-sequence"] !== String(sequence)) return reply(409);
        const rows = Number(req.headers["x-rows"]), cols = Number(req.headers["x-cols"]);
        if (![rows,cols].every(Number.isInteger) || rows < 8 || rows > 160 || cols < 32 || cols > 320) return fail();
        contact = performance.now() + disconnectMs;
        sequence++;
        const size = Buffer.alloc(4);
        size.writeUInt16BE(rows, 0); size.writeUInt16BE(cols, 2);
        child.stdio[3].write(size);
        if (length && !child.stdin.write(body)) {
          if (child.stdin.writableLength > 65536) { close(); return; }
        }
        const data = child.stdout.read();
        return data ? reply(200, data, "application/octet-stream") : reply(204);
      }
      if (req.url === "/ask" && !child && client.api && body.toString().trim()) {
        abort = new AbortController();
        const control = abort;
        const timeout = setTimeout(() => control.abort(), 120000);
        res.once("close", () => control.abort());
        res.writeHead(200, {"Content-Type":"application/x-ndjson"});
        try {
          const request = client.ask(body.toString(), control, obj => res.write(JSON.stringify(obj)+"\n"));
          activeRequest = request.then(() => true, () => false);
          await request;
        } catch {
          res.write('{"error":true}\n');
        } finally {
          clearTimeout(timeout);
          activeRequest = null;
          abort = null;
          res.end();
        }
        return;
      }
      return fail();
    } finally { busy = false; }
  }
  const server = createServer({requestTimeout:10000, headersTimeout:5000}, (req, res) => {
    serve(req, res).catch(() => {
      if (!res.headersSent) res.writeHead(502);
      res.end();
    });
  });
  return {close, listen: () => new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", () => {
      origin = "http://127.0.0.1:" + server.address().port;
      resolve(origin + "/#" + initial);
    });
  })};
}
