import { DatabaseSync } from "node:sqlite";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

export function openWorkspace(dir) {
  mkdirSync(dir, { recursive: true, mode: 0o700 });
  // One writer owns recovery. A second server cannot mark its active runs interrupted.
  const lease = new DatabaseSync(join(dir, "owner.lock.sqlite"));
  lease.exec("BEGIN EXCLUSIVE; CREATE TABLE IF NOT EXISTS lease (id INTEGER);");
  const db = new DatabaseSync(join(dir, "workspace.sqlite"));
  db.exec(`
    PRAGMA journal_mode=WAL;
    PRAGMA busy_timeout=3000;
    CREATE TABLE IF NOT EXISTS settings (
      singleton INTEGER PRIMARY KEY CHECK (singleton=1), runtime TEXT, revision INTEGER NOT NULL
    );
    INSERT OR IGNORE INTO settings VALUES (1,NULL,0);
    CREATE TABLE IF NOT EXISTS runs (
      id TEXT PRIMARY KEY, feature TEXT NOT NULL, prompt TEXT NOT NULL, runtime TEXT NOT NULL,
      revision INTEGER NOT NULL, status TEXT NOT NULL, result TEXT, image BLOB, error TEXT
    );
    CREATE TABLE IF NOT EXISTS restarts (original TEXT PRIMARY KEY, replacement TEXT NOT NULL UNIQUE);
    CREATE TABLE IF NOT EXISTS factory_state (id TEXT PRIMARY KEY, state TEXT NOT NULL);
  `);
  db.exec(
    "UPDATE runs SET status='attention',error='INTERRUPTED_OUTCOME_UNKNOWN' WHERE status='running'",
  );
  const settings = () =>
    db.prepare("SELECT runtime,revision FROM settings WHERE singleton=1").get();
  function select(runtime, revision) {
    return (
      db
        .prepare(
          "UPDATE settings SET runtime=?,revision=revision+1 WHERE singleton=1 AND revision=?",
        )
        .run(runtime, revision).changes === 1
    );
  }
  const get = (id) =>
    db
      .prepare(
        "SELECT runs.id,feature,prompt,runtime,revision,status,result,error,replacement FROM runs LEFT JOIN restarts ON restarts.original=runs.id WHERE runs.id=?",
      )
      .get(id);
  function admit(id, feature, prompt) {
    // A single SQL statement snapshots the selection and creates the run.
    const added = db
      .prepare(
        `INSERT INTO runs(id,feature,prompt,runtime,revision,status)
      SELECT ?,?,?,runtime,revision,'running' FROM settings WHERE runtime IS NOT NULL
      ON CONFLICT(id) DO NOTHING`,
      )
      .run(id, feature, prompt).changes;
    return { added, run: get(id) };
  }
  function restart(originalId, replacementId, runtime, revision) {
    db.exec("BEGIN IMMEDIATE");
    try {
      const original = get(originalId);
      if (!original) throw Error("RUN_NOT_FOUND");
      if (original.replacement) {
        const run = get(original.replacement);
        if (run.runtime !== runtime || run.revision !== revision)
          throw Error("RUN_ALREADY_RESTARTED");
        db.exec("COMMIT");
        return { added: false, run };
      }
      const current = settings();
      if (current.runtime !== runtime || current.revision !== revision)
        throw Error("SETTINGS_CHANGED");
      if (
        original.status !== "running" ||
        original.runtime === runtime ||
        original.feature === "imagine"
      )
        throw Error("RUN_NO_LONGER_ELIGIBLE");
      const { added, run } = admit(
        replacementId,
        original.feature,
        original.prompt,
      );
      if (!added) throw Error("REQUEST_ID_IN_USE");
      db.prepare("INSERT INTO restarts VALUES (?,?)").run(
        originalId,
        replacementId,
      );
      db.prepare("UPDATE runs SET status='restarted' WHERE id=?").run(
        originalId,
      );
      db.exec("COMMIT");
      return { added, run };
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
  }
  return {
    db,
    settings,
    select,
    admit,
    restart,
    get,
    close() {
      db.close();
      lease.close();
    },
  };
}
