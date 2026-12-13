import { applyExactEdits, readLines, searchLines } from "../dist/build/projectEdits.js";
import { buildPage } from "./build.mjs";
import { z } from "zod";
import { executeSandbox, projectPath, sandboxFields } from "./sandbox.mjs";
import { registerPackages } from "./packages.mjs";
const reserved = path => /(^|\/)memory\.md$/i.test(path);
const revision = z.number().int().nonnegative();
const reference = z.strictObject({ path: projectPath, revision });
const patch = z.array(z.strictObject({
  ...reference.shape,
  edits: z.array(z.strictObject({
    before: z.string().max(64000),
    after: z.string().max(64000),
  })).min(1).max(16),
})).min(1).max(12);
const file = z.strictObject({
  path: projectPath,
  text: z.string().max(64000).refine(text => text.isWellFormed() && !text.includes("\0")),
  revision,
});
export function project(db) {
  db.exec(
    "CREATE TABLE IF NOT EXISTS project_files(path TEXT PRIMARY KEY,text TEXT NOT NULL,revision INTEGER NOT NULL);CREATE TABLE IF NOT EXISTS project_changes(id INTEGER PRIMARY KEY AUTOINCREMENT,path TEXT,run TEXT)",
  );
  const list = () =>
    db
      .prepare(
        "SELECT path,revision,length(text) AS size FROM project_files ORDER BY path",
      )
      .all().filter(f => !reserved(f.path));
  const get = (path) => reserved(path) ? undefined : db
      .prepare("SELECT * FROM project_files WHERE path=?")
      .get(projectPath.parse(path));
  function change(input, run, remove = false) {
    const { path, text, revision } = file.parse(input);
    if (reserved(path)) throw Error("RESERVED_MEMORY_FILE");
    if ((get(path)?.revision ?? 0) !== revision)
      throw Error("REVISION_CHANGED");
    if (!remove && !revision && list().length >= 100)
      throw Error("PROJECT_FULL");
    const next = Number(
      db
        .prepare("INSERT INTO project_changes(path,run) VALUES(?,?)")
        .run(path, run).lastInsertRowid,
    );
    if (remove)
      db.prepare("DELETE FROM project_files WHERE path=? AND revision=?").run(
        path,
        revision,
      );
    else
      db.prepare(
        "INSERT INTO project_files VALUES (?,?,?) ON CONFLICT(path) DO UPDATE SET text=excluded.text,revision=excluded.revision",
      ).run(path, text, next);
    return { path, revision: next };
  }
  function pinned({ path, revision }) {
    const current = get(path);
    if (!current || current.revision !== revision) throw Error("REVISION_CHANGED");
    return current;
  }
  function apply(files, run) {
    if (new Set(files.map(f => f.path)).size !== files.length)
      throw Error("DUPLICATE_PATH");
    db.exec("BEGIN IMMEDIATE");
    try {
      const changes = files.map(({ path, revision, edits }) => {
        if (!revision && (edits.length !== 1 || edits[0].before !== ""))
          throw Error("NEW_FILE_EXPECTS_EMPTY_BEFORE");
        const text = revision
          ? applyExactEdits(pinned({ path, revision }).text, edits)
          : edits[0].after;
        if (text.length > 64000) throw Error("FILE_TOO_LARGE");
        return change({ path, revision, text }, run);
      });
      db.exec("COMMIT");
      return { changes };
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
  }
  return { get, list, change, pinned, apply };
}
export function registerProject(db, run, register, signal, packages) {
  const store = project(db);
  const read = (path) => {
    const f = store.get(path);
    if (!f) throw Error("PROJECT_FILE_MISSING");
    return f;
  };
  register(
    "sat_project_files",
    "List saved project files with revisions. These are separate from the owner's read-only mount.",
    {},
    store.list,
  );
  register(
    "sat_read_project",
    "Read a project file or memory note, starting at offset zero.",
    { path: projectPath, offset: z.number().int().nonnegative() },
    ({ path, offset }) => {
      const f = read(path);
      return {
        ...f,
        text: f.text.slice(offset, offset + 8000),
        nextOffset: f.text.length > offset + 8000 ? offset + 8000 : null,
      };
    },
  );
  register(
    "sat_read_lines",
    "Read project lines by 1-based inclusive range, up to 200 lines and 8000 characters. For truncated long lines use sat_read_project.",
    { path: projectPath, startLine: z.number().int().positive(), endLine: z.number().int().positive() },
    ({ path, startLine, endLine }) => {
      const { text, revision } = read(path);
      return { path, revision, ...readLines(text, startLine, endLine) };
    },
  );
  register(
    "sat_search_project",
    "Literal, case-sensitive search across project files. Use pathPrefix '' for all, startFile 0 and startLine 1. Pass back next cursor to continue. One match per line.",
    {
      query: z.string().min(1).max(200).regex(/^[^\n\r]+$/),
      pathPrefix: z.string().max(180),
      startFile: z.number().int().nonnegative(),
      startLine: z.number().int().positive(),
    },
    ({ query, pathPrefix, startFile, startLine }) => {
      const files = store.list().filter(f => f.path.startsWith(pathPrefix));
      const matches = [];
      for (let i = startFile; i < files.length; i++) {
        if (matches.length === 20) return { matches, next: { startFile: i, startLine: 1 } };
        const { path, revision } = files[i];
        const page = searchLines(read(path).text, query, i === startFile ? startLine : 1, 20 - matches.length);
        matches.push(...page.matches.map(match => ({ path, revision, ...match })));
        if (page.nextLine) return { matches, next: { startFile: i, startLine: page.nextLine } };
      }
      return { matches, next: null };
    },
  );
  register(
    "sat_apply_patch",
    "Atomically edit up to 12 distinct project files. Supply current revisions and exact unique non-overlapping before/after pairs against original text. For a new file use revision 0 and one empty before. MEMORY.md is reserved.",
    { files: patch },
    ({ files }) => store.apply(files, run.id),
  );
  register(
    "sat_save_file",
    "Save a new project text file with revision 0 or update a file with its exact revision. For requested persistent notes use memory/<topic>.md. Never store secrets.",
    file.shape,
    (a) => store.change(a, run.id),
  );
  const fields = { ...sandboxFields, files: z.array(projectPath).max(32) };
  async function execute({ language, code, files }, modules = []) {
    const result = await executeSandbox(
      {
        language,
        code,
        files: [
          ...files.map((path) => ({ path, text: read(path).text })),
          ...modules,
        ],
      },
      signal,
    );
    return { ...result, language };
  }
  register(
    "sat_verify_project",
    "Run an isolated test script against exact project revisions. Supply every file it needs. Verify exitCode, diagnostics and whether the input revisions still match.",
    { ...sandboxFields, files: z.array(reference).min(1).max(32) },
    async ({ language, code, files }) => {
      const paths = files.map(f => f.path);
      if (new Set(paths).size !== paths.length) throw Error("DUPLICATE_PATH");
      files.forEach(store.pinned);
      const result = await execute({ language, code, files: paths });
      const current = files.every(f => store.get(f.path)?.revision === f.revision);
      return { ...result, files, current };
    },
  );
  if (packages)
    registerPackages({
      db,
      run,
      signal,
      register,
      store,
      root: packages,
      fields,
      execute,
    });
  register(
    "sat_run_code",
    "Run isolated Python 3, QuickJS (console.log), or a virtual shell. Specify saved project paths in files. Python sees /project and shell starts there. No network or host access. Temporary writes expire. Inspect exitCode, stdout and stderr before claiming success.",
    fields,
    (args) => execute(args),
  );
  if (run.feature !== "build") return;
  let preview;
  register(
    "sat_prepare_preview",
    "Finish this Build using a saved HTML document and up to 8 CSS files in order. Supply exact revisions. CSS is inlined before </head>. No scripts or external resources.",
    { html: reference, styles: z.array(reference).max(8) },
    async ({ html, styles }) => {
      preview = undefined;
      if (!/\.html?$/i.test(html.path) || styles.some(f => !/\.css$/i.test(f.path)))
        throw Error("EXPECTED_HTML_AND_CSS");
      const source = store.pinned(html).text;
      const css = styles.map(f => store.pinned(f).text).join("\n");
      if (/<\/style/i.test(css)) throw Error("INVALID_STYLESHEET");
      if (css && !/<\/head\s*>/i.test(source)) throw Error("HTML_HEAD_REQUIRED");
      const result = await buildPage(run.id, css
        ? source.replace(/<\/head\s*>/i, () => "<style>" + css + "</style></head>")
        : source);
      const files = [html, ...styles];
      preview = { result, files };
      return { prepared: true, files };
    },
  );
  return () => {
    if (!preview) throw Error("BUILD_PREVIEW_REQUIRED");
    preview.files.forEach(store.pinned);
    return preview.result;
  };
}
