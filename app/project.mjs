import { z } from "zod";
import { executeSandbox, projectPath, sandboxFields } from "./sandbox.mjs";
import { workspaceFiles } from "./workspace-files.mjs";
const revision = z.number().int().nonnegative();
const file = z.strictObject({
  path: projectPath,
  text: z.string().max(64000),
  revision,
});
const moduleName = z.string().regex(/^[a-zA-Z][a-zA-Z0-9_]{0,59}$/);
export function project(db) {
  db.exec(
    "CREATE TABLE IF NOT EXISTS project_files(path TEXT PRIMARY KEY,text TEXT NOT NULL,revision INTEGER NOT NULL);CREATE TABLE IF NOT EXISTS project_changes(id INTEGER PRIMARY KEY AUTOINCREMENT,path TEXT,run TEXT)",
  );
  const list = () =>
    db
      .prepare(
        "SELECT path,revision,length(text) AS size FROM project_files ORDER BY path",
      )
      .all();
  const get = (path) =>
    db
      .prepare("SELECT * FROM project_files WHERE path=?")
      .get(projectPath.parse(path));
  function change(input, run, remove = false) {
    const { path, text, revision } = file.parse(input);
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
  return { get, list, change };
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
    "sat_save_file",
    "Save a new project text file with revision 0 or update a file with its exact revision. For requested persistent notes use memory/<topic>.md. Never store secrets.",
    file.shape,
    (a) => store.change(a, run.id),
  );
  if (packages) {
    register(
      "sat_install_module",
      "Copy one operator-approved Python module from the offline package library into the project. Use revision 0 for a new file.",
      { name: moduleName, revision },
      async ({ name, revision }) => {
        const page = await workspaceFiles(packages).read(name + ".py");
        if (page.nextOffset != null) throw Error("MODULE_TOO_LARGE");
        signal.throwIfAborted();
        if (
          db.prepare("SELECT status FROM runs WHERE id=?").get(run.id)
            ?.status !== "running"
        )
          throw Error("RUN_INTERRUPTED");
        return store.change(
          { path: name + ".py", text: page.text, revision },
          run.id,
        );
      },
    );
  }
  register(
    "sat_run_code",
    "Run isolated Python 3, QuickJS (console.log), or a virtual shell. Specify saved project paths in files. Python sees /project and shell starts there. No network or host access. Temporary writes expire. Inspect exitCode, stdout and stderr before claiming success.",
    { ...sandboxFields, files: z.array(projectPath).max(32) },
    async (a) => {
      const result = await executeSandbox(
        {
          ...a,
          files: a.files.map((path) => ({ path, text: read(path).text })),
        },
        signal,
      );
      return { ...result, language: a.language };
    },
  );
}
