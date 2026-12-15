import test from "node:test";
import assert from "node:assert/strict";
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

test("workspace initialization reports success only for a new private file", (t) => {
  const cwd = mkdtempSync(join(tmpdir(), "sat-init-"));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  const script = fileURLToPath(new URL("../deploy/init-env.sh", import.meta.url));
  const run = () => spawnSync("sh", [script], { cwd, encoding: "utf8" });
  const path = join(cwd, ".env");
  const first = run();
  assert.equal(first.status, 0);
  assert.match(first.stdout, /Created \.env/);
  assert.equal(statSync(path).mode & 0o777, 0o600);
  const original = readFileSync(path);
  for (const existing of ["file", "link"]) {
    if (existing === "link") {
      rmSync(path);
      symlinkSync("missing", path);
    }
    const second = run();
    assert.equal(second.status, 1);
    assert.doesNotMatch(second.stdout, /Created \.env/);
    if (existing === "file") assert.ok(original.equals(readFileSync(path)));
    else assert.equal(existsSync(join(cwd, "missing")), false);
  }
});
