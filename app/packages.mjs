import { createHash } from "node:crypto";
import { z } from "zod";
import { projectPath } from "./sandbox.mjs";
import { workspaceFiles } from "./workspace-files.mjs";

const language = z.enum(["python", "javascript"]);
const name = z.string().regex(/^[a-zA-Z][a-zA-Z0-9_]{0,59}$/);
const version = z.string().regex(/^\d{1,8}\.\d{1,8}\.\d{1,8}$/);
const pin = z.strictObject({ name, version });
const identity = z.strictObject({ language, name, version });
const catalog = z.strictObject({
  packages: z
    .array(
      z.strictObject({
        ...identity.shape,
        dependencies: z.array(pin).max(8),
        files: z
          .array(
            z.strictObject({
              path: projectPath,
              sha256: z.string().regex(/^[a-f0-9]{64}$/),
            }),
          )
          .min(1)
          .max(32),
      }),
    )
    .max(100),
});
const hash = (text) => createHash("sha256").update(text).digest("hex");
const fingerprint = (pkg) => hash(JSON.stringify(pkg));
const key = ({ language, name, version }) =>
  [language, name, version].join("/");

function entry(pkg) {
  const extension = pkg.language === "python" ? ".py" : ".js";
  const single = pkg.name + extension;
  if (pkg.files.length === 1 && pkg.files[0].path === single) return single;
  const main = pkg.name + (extension === ".py" ? "/__init__.py" : "/index.js");
  const paths = new Set(pkg.files.map((f) => f.path));
  if (
    paths.size !== pkg.files.length ||
    !paths.has(main) ||
    pkg.files.some(
      ({ path }) =>
        !path.startsWith(pkg.name + "/") || !path.endsWith(extension),
    )
  )
    throw Error("INVALID_PACKAGE_LAYOUT");
  return main;
}

async function loadCatalog(library) {
  let text;
  try {
    text = await library.readUtf8("catalog.json");
  } catch (error) {
    if (error.code === "ENOENT") return null;
    throw error;
  }
  let packages;
  try {
    ({ packages } = catalog.parse(JSON.parse(text)));
  } catch {
    throw Error("INVALID_PACKAGE_CATALOG");
  }
  const index = new Map();
  for (const pkg of packages) {
    entry(pkg);
    if (index.has(key(pkg))) throw Error("DUPLICATE_PACKAGE");
    index.set(key(pkg), pkg);
  }
  return index;
}

// Exact, same-language dependencies only. Resolve the whole graph before
// reading sources, writing SQLite or sending anything to the sandbox.
function resolve(index, language, roots) {
  const selected = new Map(),
    visiting = new Set();
  let count = 0;
  function visit(pin) {
    const pkg = index?.get(key({ language, ...pin }));
    if (!pkg) throw Error("PACKAGE_NOT_APPROVED");
    if (visiting.has(pkg.name)) throw Error("PACKAGE_CYCLE");
    if (selected.has(pkg.name)) {
      if (selected.get(pkg.name) !== pkg)
        throw Error("PACKAGE_VERSION_CONFLICT");
      return;
    }
    visiting.add(pkg.name);
    count += pkg.files.length;
    if (count > 32) throw Error("PACKAGE_FILE_LIMIT");
    for (const dep of pkg.dependencies) visit(dep);
    visiting.delete(pkg.name);
    selected.set(pkg.name, pkg);
  }
  for (const root of roots) visit(root);
  return [...selected.values()];
}

function verified(pkg, sources) {
  if (sources.length !== pkg.files.length)
    throw Error("PACKAGE_INTEGRITY_FAILED");
  return pkg.files.map(({ path, sha256 }, i) => {
    const text = sources[i];
    if (typeof text !== "string" || hash(text) !== sha256)
      throw Error("PACKAGE_INTEGRITY_FAILED");
    if (text.length > 64000) throw Error("PACKAGE_FILE_TOO_LARGE");
    return { path, text };
  });
}

export function registerPackages({
  db,
  run,
  signal,
  register,
  store,
  root,
  fields,
  execute,
}) {
  const library = workspaceFiles(root);
  const active = () => {
    signal.throwIfAborted();
    if (
      db.prepare("SELECT status FROM runs WHERE id=?").get(run.id)?.status !==
      "running"
    )
      throw Error("RUN_INTERRUPTED");
  };
  register(
    "sat_install_module",
    "Legacy library only. Copy one listed Python module into the project. Use revision 0 for a new file. For versioned packages use sat_install_package.",
    { name, revision: z.number().int().nonnegative() },
    async ({ name, revision }) => {
      if (await loadCatalog(library)) throw Error("USE_VERSIONED_PACKAGE");
      const text = await library.readUtf8(name + ".py");
      if (text.length > 64000) throw Error("MODULE_TOO_LARGE");
      active();
      return store.change({ path: name + ".py", text, revision }, run.id);
    },
  );
  // Versioned package tools are specific to Lightweight in this beta.
  if (run.runtime !== "lightweight") return;
  db.exec(`CREATE TABLE IF NOT EXISTS installed_packages (
    id TEXT PRIMARY KEY, fingerprint TEXT NOT NULL, sources TEXT NOT NULL, run TEXT NOT NULL
  )`);
  const current = db.prepare(
    "SELECT fingerprint FROM installed_packages WHERE id=?",
  );
  const describe = (pkg) => ({
    language: pkg.language,
    name: pkg.name,
    version: pkg.version,
    dependencies: pkg.dependencies,
    files: pkg.files.length,
    import:
      pkg.language === "python"
        ? "import " + pkg.name
        : 'import * as lib from "/project/' + entry(pkg) + '"',
    installed: current.get(key(pkg))?.fingerprint === fingerprint(pkg),
  });
  register(
    "sat_list_packages",
    "Discover approved offline packages, exact dependencies, import syntax and installation status. Start with offset 0.",
    { offset: z.number().int().nonnegative() },
    async ({ offset }) => {
      const index = await loadCatalog(library);
      if (!index) {
        const page = await library.list("", offset);
        return {
          legacyPythonModules: page.entries
            .filter(
              (e) =>
                e.kind === "file" &&
                /^[a-zA-Z][a-zA-Z0-9_]{0,59}\.py$/.test(e.name),
            )
            .map((e) => e.name.slice(0, -3)),
          nextOffset: page.nextOffset,
        };
      }
      return {
        packages: [...index.values()].slice(offset, offset + 8).map(describe),
        nextOffset: offset + 8 < index.size ? offset + 8 : null,
      };
    },
  );
  register(
    "sat_install_package",
    "Install one exact version from sat_list_packages with its pinned dependencies. Verifies offline sources without executing them. Use sat_run_with_packages to test.",
    identity.shape,
    async (input) => {
      const graph = resolve(await loadCatalog(library), input.language, [
        input,
      ]);
      const pending = [];
      let bytes = 0;
      for (const pkg of graph) {
        const sources = [];
        for (const file of pkg.files) {
          active();
          const text = await library.readUtf8(key(pkg) + "/" + file.path);
          bytes +=
            Buffer.byteLength(JSON.stringify({ path: file.path, text })) + 1;
          if (bytes > 224000) throw Error("PACKAGE_INPUT_LIMIT");
          sources.push(text);
        }
        verified(pkg, sources);
        pending.push([
          key(pkg),
          fingerprint(pkg),
          JSON.stringify(sources),
          run.id,
        ]);
      }
      active();
      db.exec("BEGIN IMMEDIATE");
      try {
        const install = db.prepare(
          "INSERT INTO installed_packages VALUES(?,?,?,?)",
        );
        for (const row of pending) {
          const existing = current.get(row[0]);
          if (!existing) install.run(...row);
          else if (existing.fingerprint !== row[1])
            throw Error("PACKAGE_VERSION_CHANGED");
        }
        if (
          db.prepare("SELECT count(*) AS n FROM installed_packages").get().n >
          100
        )
          throw Error("PACKAGE_STORE_FULL");
        db.exec("COMMIT");
      } catch (error) {
        db.exec("ROLLBACK");
        throw error;
      }
      return { packages: graph.map(describe) };
    },
  );
  register(
    "sat_uninstall_package",
    "Remove one installed package version on request. Other packages needing it must be reinstalled before use.",
    identity.shape,
    (input) => ({
      removed:
        db.prepare("DELETE FROM installed_packages WHERE id=?").run(key(input))
          .changes === 1,
    }),
  );
  register(
    "sat_run_with_packages",
    "Run isolated Python or QuickJS with installed exact package versions and their dependencies. See sat_list_packages for imports. Put only additional project paths in files. No network or host. Check exitCode, stderr and stdout.",
    { ...fields, language, packages: z.array(pin).min(1).max(8) },
    async (input) => {
      const graph = resolve(
        await loadCatalog(library),
        input.language,
        input.packages,
      );
      active();
      const modules = [];
      const read = db.prepare(
        "SELECT fingerprint,sources FROM installed_packages WHERE id=?",
      );
      for (const pkg of graph) {
        if (
          input.files.some((path) =>
            [pkg.name, pkg.name + ".py", pkg.name + ".js"].includes(
              path.split("/")[0],
            ),
          )
        )
          throw Error("PACKAGE_PATH_CONFLICT");
        const row = read.get(key(pkg));
        if (!row) throw Error("PACKAGE_NOT_INSTALLED");
        if (row.fingerprint !== fingerprint(pkg))
          throw Error("PACKAGE_VERSION_CHANGED");
        modules.push(...verified(pkg, JSON.parse(row.sources)));
      }
      if (modules.length + input.files.length > 32)
        throw Error("PACKAGE_FILE_LIMIT");
      return execute(input, modules);
    },
  );
}
