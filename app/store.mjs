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
        "SELECT id,feature,prompt,runtime,revision,status,result,error FROM runs WHERE id=?",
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
  return {
    db,
    settings,
    select,
    admit,
    get,
    close() {
      db.close();
      lease.close();
    },
  };
}
