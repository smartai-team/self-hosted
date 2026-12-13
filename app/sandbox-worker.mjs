// Disposable child. No inherited credentials, network, native addons or host workspace.
// Only bundled WASM binaries and the virtual shell are executed. Never eval user scripts.
import { readFileSync } from "node:fs";
import { WASI, WASIContext } from "@runno/wasi";
import { unpackTar } from "modern-tar";
import { gunzipSync } from "node:zlib";
const { language, code, files } = JSON.parse(readFileSync(0, "utf8"));
let stdout = "",
  stderr = "",
  exitCode = 1;
const limit = 16000;
if (language === "shell") {
  const { Bash } = await import("just-bash");
  const shell = new Bash({
    files: Object.fromEntries(files.map((f) => ["/project/" + f.path, f.text])),
    cwd: "/project",
    executionLimitProfile: "hardened",
    commands: [
      "ls",
      "pwd",
      "cat",
      "wc",
      "sort",
      "uniq",
      "head",
      "tail",
      "cut",
      "grep",
      "tr",
      "test",
      "echo",
      "printf",
      "find",
      "mkdir",
      "cp",
      "mv",
      "touch",
      "diff",
      "sed",
      "awk",
      "jq",
      "date",
      "basename",
      "dirname",
      "true",
      "false",
    ],
    executionLimits: {
      maxFileSystemBytes: 2097152,
      maxCommandCount: 120,
      maxLoopIterations: 5000,
      maxOutputSize: limit,
    },
  });
  ({ stdout, stderr, exitCode } = await shell.exec(code));
} else {
  const python = language === "python";
  const dir = new URL("./langs/", import.meta.resolve("@runno/sandbox"));
  const binary = readFileSync(
    new URL(python ? "python-3.11.3.wasm" : "wasmedge_quickjs.wasm", dir),
  );
  const fs = {};
  if (python) {
    const archive = readFileSync(new URL("python-3.11.3.tar.gz", dir));
    for (const { header, data } of await unpackTar(
      gunzipSync(archive, { maxOutputLength: 64000000 }),
    )) {
      if (!header.name.startsWith("usr/") || !data?.length) continue;
      const path = "/" + header.name;
      const stamp = new Date();
      fs[path] = {
        path,
        content: data,
        mode: "binary",
        timestamps: { access: stamp, modification: stamp, change: stamp },
      };
    }
  }
  const now = new Date();
  const add = (path, content) => {
    fs[path] = {
      path,
      content,
      mode: "string",
      timestamps: { access: now, modification: now, change: now },
    };
  };
  for (const f of files) add("/project/" + f.path, f.text);
  add(
    "/program",
    python ? 'import sys\nsys.path.insert(0, "/project")\n' + code : code,
  );
  const context = new WASIContext({
    args: [python ? "python" : "quickjs", "/program"],
    fs,
    env: {},
    stdin: () => null,
    stdout: (s) => {
      stdout = (stdout + s).slice(0, limit + 1);
    },
    stderr: (s) => {
      stderr = (stderr + s).slice(0, limit + 1);
    },
  });
  ({ exitCode } = await WASI.start(
    new Response(binary, { headers: { "Content-Type": "application/wasm" } }),
    context,
  ));
  // The bundled QuickJS WASM reports syntax, import and runtime failures on
  // stderr while returning zero. Treat any diagnostic as a failed JS check.
  if (!python && stderr && exitCode === 0) exitCode = 1;
}
process.stdout.write(
  JSON.stringify({
    exitCode,
    stdout: stdout.slice(0, limit),
    stderr: stderr.slice(0, limit),
    truncated: stdout.length > limit || stderr.length > limit,
  }),
);
