import http from "node:http";
import net from "node:net";
// Expose only the two device-token endpoints to the isolated browser network.
http
  .createServer(async (req, res) => {
    if (
      req.method !== "POST" ||
      ![
        "/api/computer/next",
        "/api/computer/apply",
        "/api/computer/handoff",
      ].includes(req.url) ||
      !/^Bearer [A-Za-z0-9_-]{43}$/.test(req.headers.authorization || "")
    ) {
      res.writeHead(403).end();
      return;
    }
    const chunks = [];
    let bytes = 0;
    try {
      for await (const chunk of req) {
        bytes += chunk.length;
        if (bytes > 96000) {
          res.writeHead(413).end();
          return;
        }
        chunks.push(chunk);
      }
      const upstream = await fetch("http://workspace:3780" + req.url, {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(125000),
        headers: {
          authorization: req.headers.authorization,
          "content-type": "application/json",
        },
        body: Buffer.concat(chunks),
      });
      res
        .writeHead(upstream.status, {
          "content-type": "application/json",
          "cache-control": "no-store",
        })
        .end(await upstream.text());
    } catch {
      res.writeHead(502).end();
    }
  })
  .listen(3781);

// Publish the viewer through the edge container. The browser has only its
// internal network; the VNC password is checked inside its own container.
net
  .createServer((client) => {
    const viewer = net.connect(6080, "computer");
    function close() {
      client.destroy();
      viewer.destroy();
    }
    client.on("error", close).on("close", close);
    viewer.on("error", close).on("close", close);
    client.pipe(viewer).pipe(client);
  })
  .listen(6080);
