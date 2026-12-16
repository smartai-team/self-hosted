import { createHash, randomUUID } from "node:crypto";
import { z } from "zod";
import { workspaceOperations, assignedModels } from "./operations.mjs";

const fingerprint = (value) =>
  createHash("sha256").update(JSON.stringify(value)).digest("hex");

// Only the authenticated owner can resolve a review. Neither the model nor a
// paired device receives a capability to approve its own proposal.
export function chatActions(db,available=()=>true) {
  const work = workspaceOperations(db);
  db.exec(`CREATE TABLE IF NOT EXISTS chat_actions(
    id TEXT PRIMARY KEY, run TEXT NOT NULL, kind TEXT NOT NULL,
    status TEXT NOT NULL, payload TEXT NOT NULL, created INTEGER NOT NULL,
    UNIQUE(run,kind,payload)
  );`);
  const timer = (id) => db.prepare("SELECT * FROM timers WHERE id=?").get(id);
  const list = (run) =>
    db
      .prepare("SELECT * FROM chat_actions WHERE run=? ORDER BY rowid")
      .all(run)
      .map((row) => ({ ...row, payload: JSON.parse(row.payload) }));
  function record(run, kind, payload, status = "pending") {
    const encoded = JSON.stringify(payload);
    const existing = db
      .prepare(
        "SELECT id,status FROM chat_actions WHERE run=? AND kind=? AND payload=?",
      )
      .get(run, kind, encoded);
    if (existing) return existing;
    const id = randomUUID();
    db.prepare("INSERT INTO chat_actions VALUES(?,?,?,?,?,?)").run(
      id,
      run,
      kind,
      status,
      encoded,
      Date.now(),
    );
    return { id, status };
  }
  function resolve(id, approve) {
    db.exec("BEGIN IMMEDIATE");
    try {
      const row = db
        .prepare(
          `SELECT a.* FROM chat_actions a JOIN runs r ON r.id=a.run
        WHERE a.id=? AND a.status='pending' AND r.status='complete'`,
        )
        .get(id);
      if (!row) throw Error("REVIEW_UNAVAILABLE");
      const p = JSON.parse(row.payload);
      if (approve) {
        const op = work.get(p.operation);
        if (
          !op ||
          op.revision !== p.revision ||
          fingerprint(op) !== p.fingerprint
        )
          throw Error("WORK_CHANGED");
        if (row.kind === "publish" && op.kind === "artifact" && !op.published) {
          work.save(op.id, op.revision, {
            kind: "artifact",
            name: op.name,
            body: op.body,
            published: true,
          });
        } else if (row.kind === "schedule" && work.runnable(op)) {
          if(!available(op))throw Error("AGENT_MODEL_UNAVAILABLE");
          if (p.previous) {
            const old = timer(p.previous.id);
            if (
              !old ||
              old.operation !== op.id ||
              old.minutes !== p.previous.minutes ||
              old.brief !== p.previous.brief ||
              old.next !== p.previous.next
            )
              throw Error("SCHEDULE_CHANGED");
            db.prepare("DELETE FROM timers WHERE id=?").run(old.id);
          }
          work.schedule(p.previous?.id ?? id, op.id, p.brief, p.minutes);
        } else throw Error("REVIEW_UNAVAILABLE");
      }
      const status = approve ? "approved" : "declined";
      db.prepare("UPDATE chat_actions SET status=? WHERE id=?").run(status, id);
      db.exec("COMMIT");
      return { status };
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
  }
  return { list, record, resolve, timer };
}

export function registerChatActions(db, run, register, writable) {
  const work = workspaceOperations(db);
  const actions = chatActions(db);
  const id = z.string().uuid();
  const revision = z.number().int().positive();
  const name = z.string().trim().min(1).max(64);
  const task = {
    name,
    body: z.string().max(6000),
    status: z.enum(["open", "doing", "blocked", "review", "needs_approval", "done"]),
  };
  const artifact = { name, body: z.string().min(1).max(24000) };
  const schedule = {
    minutes: z.number().int().min(1).max(525600),
    brief: z.string().trim().min(1).max(6000),
  };
  register(
    "sat_list_schedules",
    "List recurring schedules, their IDs and saved operation IDs. Next is Unix milliseconds.",
    {
      offset: z.number().int().min(0).max(1048576),
    },
    (a) =>
      db
        .prepare("SELECT * FROM timers ORDER BY next,id LIMIT 10 OFFSET ?")
        .all(a.offset),
  );
  if (!writable) return;
  function save(kind, data, ref) {
    const current = ref && work.get(ref.id);
    if (
      ref &&
      (!current || current.kind !== kind || current.revision !== ref.revision)
    )
      throw Error("WORK_CHANGED");
    // A tool echoing unchanged fields must not consume a new revision.
    // Keep the revision check above so stale requests still fail closed.
    if (ref && kind === "task" && current.name === data.name &&
        current.body === data.body && current.status === data.status)
      return current;
    if (current?.published) throw Error("EDIT_PUBLIC_ARTIFACT_IN_WORKSPACE");
    const value = {
      ...data,
      kind,
      ...(kind === "artifact" ? { published: false } : {}),
    };
    // A repeated tool request in one turn must not create two tasks or drafts.
    const prior = actions
      .list(run.id)
      .find(
        (item) =>
          item.kind === kind &&
          !ref &&
          item.payload.created &&
          JSON.stringify(item.payload.value) === JSON.stringify(value),
      );
    if (prior) return work.get(prior.payload.id);
    db.exec("BEGIN IMMEDIATE");
    try {
      const item = work.save(
        ref?.id ?? randomUUID(),
        ref?.revision ?? 0,
        value,
      );
      actions.record(
        run.id,
        kind,
        { id: item.id, revision: item.revision, created: !ref, value },
        "saved",
      );
      db.exec("COMMIT");
      return item;
    } catch (error) {
      db.exec("ROLLBACK");
      throw error;
    }
  }
  register(
    "sat_create_task",
    "Create a task requested by the owner. Default status open.",
    task,
    (a) => save("task", a),
  );
  register(
    "sat_update_task",
    "Read the current task first. Supply its exact revision and preserve unchanged fields.",
    { id, revision, ...task },
    ({ id, revision, ...value }) => save("task", value, { id, revision }),
  );
  register(
    "sat_draft_artifact",
    "Save a new private text artifact.",
    artifact,
    (a) => save("artifact", a),
  );
  register(
    "sat_update_artifact",
    "Update a private draft using its current revision.",
    { id, revision, ...artifact },
    ({ id, revision, ...value }) => save("artifact", value, { id, revision }),
  );
  register(
    "sat_publish_artifact",
    "Request owner review of a private artifact for public access. Pending means unpublished.",
    { id, revision },
    (a) => {
      const op = work.get(a.id);
      if (op?.kind !== "artifact" || op.revision !== a.revision)
        throw Error("WORK_CHANGED");
      if (op.published)
        return { status: "published", path: "/published/" + op.id };
      return actions.record(run.id, "publish", {
        operation: op.id,
        fingerprint: fingerprint(op),
        revision: op.revision,
        name: op.name,
        body: op.body,
      });
    },
  );
  function propose(operation, input, previous = null) {
    const op = work.get(operation);
    if (!work.runnable(op)) throw Error("OPERATION_UNAVAILABLE");
    return actions.record(run.id, "schedule", {
      operation,
      fingerprint: fingerprint(op),
      revision: op.revision,
      name: op.name,
      models:assignedModels(op).map(m=>m||"Workspace default").concat(op.kind==="factory"?["Workspace intake and review"]:[]),
      previous,
      ...input,
    });
  }
  register(
    "sat_create_schedule",
    "Request owner approval to repeat a saved runnable operation every N minutes. First run is one interval after approval. No wall-clock scheduling.",
    { operation: id, ...schedule },
    ({ operation, ...input }) => propose(operation, input),
  );
  register(
    "sat_update_schedule",
    "Request owner approval to change an existing interval and brief. Use the schedule ID. Restarts the interval after approval.",
    { id, ...schedule },
    ({ id, ...input }) => {
      const previous = actions.timer(id);
      if (!previous) throw Error("SCHEDULE_NOT_FOUND");
      return propose(previous.operation, input, previous);
    },
  );
}
