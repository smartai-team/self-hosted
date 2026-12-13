import test from "node:test";
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import {
  cp,
  mkdir,
  mkdtemp,
  readFile,
  rm,
  symlink,
  writeFile,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openWorkspace } from "./store.mjs";
import { createSatTools } from "./sat-tools.mjs";

const series = { name: "series", version: "1.0.0" };
const python = { language: "python", ...series };
const js = { language: "javascript", ...series };
const script = {
  language: "python",
  packages: [series],
  files: [],
  code: 'import series, os\nassert not os.environ\nprint(series.summarize([40,44])["mean"])',
};
async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(), "sat-packages-"));
  const root = join(dir, "modules");
  await cp(new URL("../docs/example-modules", import.meta.url), root, {
    recursive: true,
  });
  const ws = openWorkspace(dir);
  t.after(async () => {
    ws.close();
    await rm(dir, { recursive: true, force: true });
  });
  ws.select("lightweight", 0);
  async function turn(grants = { project: true, packages: root }) {
    const { run } = ws.admit(
      randomUUID(),
      "chat",
      "Install series and run tests",
    );
    return (
      await createSatTools(
        ws,
        run,
        dir,
        () => {},
        new AbortController().signal,
        undefined,
        grants,
      )
    ).toolkit.invoke;
  }
  const path = join(root, "catalog.json");
  const catalog = JSON.parse(await readFile(path, "utf8"));
  const save = () => writeFile(path, JSON.stringify(catalog));
  return { root, turn, invoke: await turn(), catalog, save, db: ws.db };
}

test("exact Python dependencies install atomically and persist across authorized turns only", async (t) => {
  const { root, turn, invoke, db } = await fixture(t);
  for (const grants of [{ packages: root }, { project: true }]) {
    const restricted = await turn(grants);
    await assert.rejects(restricted("sat_list_packages", {}), /UNKNOWN_TOOL/);
    await assert.rejects(
      restricted("sat_install_package", python),
      /UNKNOWN_TOOL/,
    );
  }
  await assert.rejects(
    invoke("sat_install_module", { name: "unused", revision: 0 }),
    /USE_VERSIONED_PACKAGE/,
  );
  await assert.rejects(
    invoke("sat_run_with_packages", script),
    /PACKAGE_NOT_INSTALLED/,
  );
  const available = await invoke("sat_list_packages", {});
  assert.deepEqual(
    available.packages.find(
      (p) => p.language === "python" && p.name === "series",
    ).dependencies,
    [{ name: "average", version: "1.0.0" }],
  );
  const installed = await invoke("sat_install_package", python);
  assert.deepEqual(
    installed.packages.map((p) => p.name),
    ["average", "series"],
  );
  assert.ok(installed.packages.every((p) => p.installed));
  await invoke("sat_install_package", python);
  assert.equal(
    db.prepare("SELECT count(*) AS n FROM installed_packages").get().n,
    2,
  );
  assert.deepEqual(await invoke("sat_project_files", {}), []);
  const next = await turn();
  const plain = await next("sat_run_code", {
    language: "python",
    code: "import series",
    files: [],
  });
  assert.notEqual(plain.exitCode, 0);
  await assert.rejects(
    (await turn({ packages: root }))("sat_run_with_packages", script),
    /UNKNOWN_TOOL/,
  );
  const result = await next("sat_run_with_packages", script);
  assert.equal(result.exitCode, 0, result.stderr);
  assert.equal(result.stdout.trim(), "42.0");
  await assert.rejects(
    next("sat_run_with_packages", { ...script, files: ["series.py"] }),
    /PACKAGE_PATH_CONFLICT/,
  );
  db.prepare("UPDATE installed_packages SET sources=? WHERE id=?").run(
    '["print(123)"]',
    "python/average/1.0.0",
  );
  await assert.rejects(
    next("sat_run_with_packages", script),
    /PACKAGE_INTEGRITY_FAILED/,
  );
  await next("sat_uninstall_package", { ...python, name: "average" });
  await assert.rejects(
    next("sat_run_with_packages", script),
    /PACKAGE_NOT_INSTALLED/,
  );
});

test("QuickJS imports real ES modules, reports failed imports and exceptions, and honors revocation", async (t) => {
  const { invoke, catalog, save } = await fixture(t);
  const {
    packages: [pkg],
  } = await invoke("sat_install_package", js);
  const run = (code) =>
    invoke("sat_run_with_packages", {
      language: "javascript",
      packages: [series],
      files: [],
      code,
    });
  const result = await run(
    pkg.import +
      "; console.log(lib.summarize([40,44]).mean,typeof process,typeof fetch)",
  );
  assert.equal(result.exitCode, 0, result.stderr);
  assert.equal(result.stdout.trim(), "42 undefined undefined");
  for (const code of [
    pkg.import + "; lib.summarize([])",
    'import "/project/missing.js"',
  ]) {
    const failed = await run(code);
    assert.notEqual(failed.exitCode, 0);
    assert.ok(failed.stderr);
  }
  catalog.packages = [];
  await save();
  await assert.rejects(run("console.log(1)"), /PACKAGE_NOT_APPROVED/);
});

test("tampered, linked or malformed packages fail without leaving partial dependencies", async (t) => {
  const { root, invoke, db, catalog, save } = await fixture(t);
  const source = join(root, "python/series/1.0.0/series/summary.py");
  const install = () => invoke("sat_install_package", python);
  await writeFile(source, "raise Exception()");
  await assert.rejects(install(), /PACKAGE_INTEGRITY_FAILED/);
  await rm(source);
  await symlink(join(root, "catalog.json"), source);
  await assert.rejects(install(), /WORKSPACE_PATH_UNAVAILABLE/);
  const pkg = catalog.packages.find(
    (p) => p.name === "series" && p.language === "python",
  );
  pkg.files[0].path = "../outside.py";
  await save();
  await assert.rejects(install(), /INVALID_PACKAGE_CATALOG/);
  pkg.files[0].path = "series/__init__.py";
  pkg.postinstall = "anything";
  await save();
  await assert.rejects(install(), /INVALID_PACKAGE_CATALOG/);
  delete pkg.postinstall;
  pkg.dependencies = [series];
  await save();
  await assert.rejects(install(), /PACKAGE_CYCLE/);
  assert.equal(
    db.prepare("SELECT count(*) AS n FROM installed_packages").get().n,
    0,
  );
});

test("larger files and strict version pins, conflicts and immutable snapshots", async (t) => {
  const { root, invoke, catalog, save, db } = await fixture(t);
  await invoke("sat_install_package", python);
  const dep = catalog.packages.find((p) => p.name === "average");
  const text = "#" + "a".repeat(9000) + "\ndef mean(values): return 35\n";
  const changed = createHash("sha256").update(text).digest("hex");
  dep.files[0].sha256 = changed;
  await save();
  await assert.rejects(
    invoke("sat_run_with_packages", script),
    /PACKAGE_VERSION_CHANGED/,
  );
  const { name } = dep;
  const next = { name, version: "2.0.0" };
  const dir = join(root, "python/average/2.0.0");
  await mkdir(dir);
  await writeFile(join(dir, "average.py"), text);
  catalog.packages.push({ ...dep, ...next });
  await save();
  await invoke("sat_install_package", { language: "python", ...next });
  const result = await invoke("sat_run_with_packages", {
    ...script,
    packages: [next],
    code: "import average\nprint(average.mean([2]))",
  });
  assert.equal(result.stdout.trim(), "35");
  await assert.rejects(
    invoke("sat_run_with_packages", { ...script, packages: [series, next] }),
    /PACKAGE_VERSION_CONFLICT/,
  );
  await assert.rejects(
    invoke("sat_install_package", { ...python, version: "latest" }),
    /INVALID_TOOL_ARGUMENTS/,
  );
  db.exec("UPDATE runs SET status='attention'");
  await assert.rejects(
    invoke("sat_install_package", python),
    /RUN_INTERRUPTED/,
  );
});
