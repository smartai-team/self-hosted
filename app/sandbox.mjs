import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import { z } from "zod";
export const projectPath = z
  .string()
  .max(180)
  .regex(
    /^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*(?:\/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*){0,7}$/,
  );
export const sandboxFields = {
  language: z.enum(["python", "javascript", "shell"]),
  code: z.string().min(1).max(20000),
};
const request = z.strictObject({
  ...sandboxFields,
  files: z
    .array(z.strictObject({ path: projectPath, text: z.string().max(64000) }))
    .max(32),
});
let busy = false;
export async function executeSandbox(input, signal) {
  signal?.throwIfAborted();
  const payload = JSON.stringify(request.parse(input));
  if (Buffer.byteLength(payload) > 256000) throw Error("SANDBOX_INPUT_LIMIT");
  if (busy) throw Error("SANDBOX_BUSY");
  busy = true;
  try {
    return await new Promise((resolve, reject) => {
      const worker = fileURLToPath(
        new URL("./sandbox-worker.mjs", import.meta.url),
      );
      const modules = fileURLToPath(
        new URL("../node_modules", import.meta.url),
      );
      const child = spawn(
        process.execPath,
        [
          "--permission",
          "--allow-fs-read=" + worker,
          "--allow-fs-read=" + modules,
          "--max-old-space-size=192",
          "--wasm-max-mem-pages=2048",
          "--disable-proto=throw",
          worker,
        ],
        { cwd: modules, env: {}, stdio: ["pipe", "pipe", "ignore"] },
      );
      let result = "",
        error;
      const stop = (code) => {
        error = code;
        child.kill("SIGKILL");
      };
      const abort = () => stop("RUN_INTERRUPTED");
      const timer = setTimeout(() => stop("SANDBOX_TIMEOUT"), 8000);
      signal?.addEventListener("abort", abort, { once: true });
      child.on("error", () => {
        error = "SANDBOX_UNAVAILABLE";
      });
      child.stdin.on("error", () => {});
      child.stdout.setEncoding("utf8");
      child.stdout.on("data", (chunk) => {
        result += chunk;
        if (result.length > 220000) stop("OUTPUT_LIMIT");
      });
      child.on("close", (status) => {
        clearTimeout(timer);
        signal?.removeEventListener("abort", abort);
        try {
          if (status !== 0 || error) throw Error();
          resolve(
            z
              .strictObject({
                exitCode: z.number().int(),
                stdout: z.string().max(16000),
                stderr: z.string().max(16000),
                truncated: z.boolean(),
              })
              .parse(JSON.parse(result)),
          );
        } catch {
          reject(Error(error || "SANDBOX_FAILED"));
        }
      });
      child.stdin.end(payload);
    });
  } finally {
    busy = false;
  }
}
