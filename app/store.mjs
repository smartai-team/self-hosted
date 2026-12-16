import { DatabaseSync } from "node:sqlite";
import { mkdirSync } from "node:fs";
import { join } from "node:path";

export function openWorkspace(dir, initialModel = null) {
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
    CREATE TABLE IF NOT EXISTS runs (
      id TEXT PRIMARY KEY, feature TEXT NOT NULL, prompt TEXT NOT NULL, runtime TEXT NOT NULL,
      revision INTEGER NOT NULL, status TEXT NOT NULL, result TEXT, image BLOB, error TEXT
    );
    CREATE TABLE IF NOT EXISTS child_runs (parent TEXT NOT NULL, feature TEXT NOT NULL, child TEXT NOT NULL UNIQUE, PRIMARY KEY(parent,feature));
    CREATE TABLE IF NOT EXISTS restarts (original TEXT PRIMARY KEY, replacement TEXT NOT NULL UNIQUE);
    CREATE TABLE IF NOT EXISTS tool_history (
      id INTEGER PRIMARY KEY, run TEXT NOT NULL, tool TEXT NOT NULL, status TEXT NOT NULL, elapsed INTEGER
    );
    CREATE INDEX IF NOT EXISTS tool_history_run ON tool_history(run);
    UPDATE tool_history SET status='interrupted' WHERE status='started';
    CREATE TABLE IF NOT EXISTS factory_state (id TEXT PRIMARY KEY, state TEXT NOT NULL);
  `);
  if (!db.prepare("PRAGMA table_info(runs)").all().some(column => column.name === "operation")) {
    db.exec("ALTER TABLE runs ADD COLUMN operation TEXT");
  }
  db.exec(
    "UPDATE runs SET status='attention',error='INTERRUPTED_OUTCOME_UNKNOWN' WHERE status='running'",
  );
  for(const table of ["runs","settings"]){
    if(!db.prepare("PRAGMA table_info("+table+")").all().some(c=>c.name==="modelId"))
      db.exec("ALTER TABLE "+table+" ADD COLUMN modelId TEXT");
  }
  // Seed once, after any legacy schema upgrade. A restart must never change
  // the saved provider, or start an existing unconfigured workspace's jobs.
  db.prepare(`INSERT OR IGNORE INTO settings(singleton,runtime,revision,modelId)
    VALUES (1,?,0,?)`).run(initialModel ? "lightweight" : null, initialModel);
  const settings = () =>
    db.prepare("SELECT runtime,revision,modelId FROM settings WHERE singleton=1").get();
  db.exec(`CREATE INDEX IF NOT EXISTS build_versions ON runs(
    json_extract(operation,'$.buildRoot'), json_extract(operation,'$.version')
  ) WHERE feature='build'`);
  function select(runtime, revision, modelId=null) {
    return (
      db
        .prepare(
          "UPDATE settings SET runtime=?,modelId=?,revision=revision+1 WHERE singleton=1 AND revision=?",
        )
        .run(runtime, modelId, revision).changes === 1
    );
  }
  function get(id) {
    const row = db
      .prepare(
        "SELECT runs.id,feature,prompt,runtime,revision,modelId,status,result,error,replacement,operation FROM runs LEFT JOIN restarts ON restarts.original=runs.id WHERE runs.id=?",
      )
      .get(id);
    return row && { ...row, operation: row.operation ? JSON.parse(row.operation) : null };
  }
  function saveMacResult(id, result) {
    db.prepare(`INSERT INTO runs(id,feature,prompt,runtime,revision,status,result)
      SELECT ?, 'chat', 'Mac task result', 'lightweight', revision, 'complete', ? FROM settings WHERE singleton=1
      ON CONFLICT(id) DO NOTHING`).run(id, result);
    const row = get(id);
    return row?.feature === "chat" && row.prompt === "Mac task result" && row.status === "complete" && row.result === result;
  }
  function admit(id, feature, prompt, operation = null) {
    // A single SQL statement snapshots the selection and creates the run.
    const added = db
      .prepare(
        `INSERT INTO runs(id,feature,prompt,runtime,revision,status,operation,modelId)
      SELECT ?,?,?,runtime,revision,'running',?,modelId FROM settings WHERE runtime IS NOT NULL
      ON CONFLICT(id) DO NOTHING`,
      )
      .run(id, feature, prompt, operation ? JSON.stringify(operation) : null).changes;
    return { added, run: get(id) };
  }
  function admitChild(parentId, feature, prompt, id, operation = null) {
    const parent = get(parentId);
    if (
      parent?.status !== "running" ||
      parent.feature !== "chat"
    )
      throw Error("PARENT_RUN_INACTIVE");
    const existing = db
      .prepare("SELECT child FROM child_runs WHERE parent=? AND feature=?")
      .get(parentId, feature);
    if (existing) {
      const run = get(existing.child);
      if (run.prompt !== prompt || run.operation?.id !== operation?.id) throw Error("FEATURE_ALREADY_STARTED");
      return { added: false, run };
    }
    db.exec("BEGIN IMMEDIATE");
    try {
      db.prepare(
        "INSERT INTO runs(id,feature,prompt,runtime,revision,status,operation,modelId) VALUES (?,?,?,?,?,'running',?,?)",
      ).run(id, feature, prompt, parent.runtime, parent.revision, operation ? JSON.stringify(operation) : null,parent.modelId);
      db.prepare("INSERT INTO child_runs VALUES (?,?,?)").run(
        parentId,
        feature,
        id,
      );
      db.exec("COMMIT");
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
    return { added: true, run: get(id) };
  }
  function admitDelegate(parent, role, brief, id) {
    db.exec("BEGIN IMMEDIATE");
    try {
      const source = get(parent);
      if (source?.feature !== "delegation" || source.status !== "running" || source.operation?.agent !== role)
        throw Error("PARENT_RUN_INACTIVE");
      db.prepare("INSERT INTO runs(id,feature,prompt,runtime,revision,status,operation,modelId) VALUES(?,'agent',?,?,?,'running',?,?)")
        .run(id, brief, source.operation.agentModel ? "lightweight" : source.runtime, source.revision, JSON.stringify({ parent, role }),source.operation.agentModel ?? source.modelId);
      db.prepare("INSERT INTO child_runs VALUES(?,?,?)").run(parent, "agent", id);
      db.exec("COMMIT");
      return get(id);
    } catch (e) { db.exec("ROLLBACK"); throw e; }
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
        (original.feature === "build" && original.operation?.buildBase) ||
        ["imagine", "agent"].includes(original.feature)
      )
        throw Error("RUN_NO_LONGER_ELIGIBLE");
      const { added, run } = admit(
        replacementId,
        original.feature,
        original.prompt,
        original.operation,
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
    admitChild,
    admitDelegate,
    saveMacResult,
    restart,
    get,
    close() {
      db.close();
      lease.close();
    },
  };
}
