import { z } from "zod";

// Generated HTML is never executed to discover a collection. The schema
// declares ordered labels and types only, with no SQL, paths or actions.
export const formInstructions =
  ' For an intake form, waitlist or record tracker, include one HTML comment like ' +
  '<!-- SAT_FORM {"title":"Waitlist","fields":[{"label":"Name","type":"text","required":true},{"label":"Email","type":"email","required":true}]} -->. ' +
  'Provide 1 to 8 fields. Types are text, email, date, number and textarea. ' +
  'The owner tests and manages records in a private panel below the page. ' +
  'Never request credentials, include real records or promise public submissions. ' +
  'Preserve any existing SAT_FORM declaration unchanged.';

const label = z.string().trim().min(1).max(60)
  .regex(/^[^<>\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]+$/u)
  .refine(s => !/password|passcode|api[ _-]?key|secret|credit card|access token/i.test(s));
const schema = z.strictObject({
  title: label,
  fields: z.array(z.strictObject({
    label, type: z.enum(["text", "textarea", "email", "date", "number"]),
    required: z.boolean(),
  })).min(1).max(8),
}).refine(({fields}) => new Set(fields.map(f => f.label.toLowerCase())).size === fields.length);

const declaration = /<!--\s*SAT_FORM\b/g;
function parseForm(html) {
  const matches = [...html.matchAll(declaration)];
  if (!matches.length) return null;
  const start = matches[0].index + matches[0][0].length;
  const end = html.indexOf("-->", start);
  if (matches.length === 1 && end > start && end - start <= 4096) {
    try { return schema.parse(JSON.parse(html.slice(start, end))); }
    catch { /* Keep a static preview available with a visible diagnostic. */ }
  }
  return { error: "INVALID_FORM" };
}

// Pin the collection to the first valid definition on this branch. A source
// edit cannot select a different collection or reinterpret existing values.
export function buildForm(workspace, run) {
  if (run?.feature !== "build" || run.status !== "complete") return null;
  const requested = parseForm(run.result || "");
  const origin = run.operation?.formRoot;
  const form = origin ? parseForm(workspace.get(origin)?.result || "") : requested;
  if (!form || form.error) return form;
  return {
    ...form, collection: origin || run.id,
    inherited: Boolean(origin && JSON.stringify(requested) !== JSON.stringify(form)),
  };
}

const request = z.strictObject({
  build: z.string().uuid(),
  id: z.string().uuid(),
  revision: z.number().int().nonnegative(),
  values: z.array(z.string().trim().max(500).refine(s => s.isWellFormed() && !s.includes("\0"))).max(8).nullable(),
});
function validValue(field, value) {
  if (!value) return !field.required;
  switch (field.type) {
    case "date": return z.iso.date().safeParse(value).success;
    case "email": return z.email().safeParse(value).success;
    case "number": return /^-?\d+(?:\.\d+)?$/.test(value) && Number.isFinite(Number(value));
    case "text": return !/[\r\n]/.test(value);
    case "textarea": return true;
  }
}

export function buildRecords(workspace) {
  const db = workspace.db;
  db.exec(`CREATE TABLE IF NOT EXISTS build_records(
    seq INTEGER PRIMARY KEY AUTOINCREMENT, collection TEXT NOT NULL, id TEXT NOT NULL,
    revision INTEGER NOT NULL, payload TEXT, updated INTEGER NOT NULL, UNIQUE(collection,id)
  );
  CREATE INDEX IF NOT EXISTS build_records_visible ON build_records(collection,seq)
    WHERE payload IS NOT NULL;`);
  function formFor(id) {
    const form = buildForm(workspace, workspace.get(id));
    if (!form?.collection) throw Error("FORM_UNAVAILABLE");
    return form;
  }
  function list(id, before = Number.MAX_SAFE_INTEGER) {
    const { collection } = formFor(id);
    if (!Number.isSafeInteger(before) || before < 1) throw Error("INVALID_CURSOR");
    const rows = db.prepare(`SELECT seq,id,revision,payload,updated FROM build_records
      WHERE collection=? AND payload IS NOT NULL AND seq<? ORDER BY seq DESC LIMIT 21`)
      .all(collection, before);
    return {
      records: rows.slice(0,20).map(({ id, revision, updated, payload }) =>
        ({ id, revision, updated, values: JSON.parse(payload) })),
      next: rows.length > 20 ? rows[19].seq : null,
    };
  }

  // One workspace writer. Keep the checks and conditional write synchronous.
  // Deleted rows keep only their ID and revision so a retried create cannot
  // bring them back. Null is an explicit delete, never an omitted field.
  function save(input) {
    const parsed = request.safeParse(input);
    if (!parsed.success) throw Error("INVALID_RECORD");
    const { build, id, revision, values } = parsed.data;
    const { collection, fields } = formFor(build);
    if (values && (values.length !== fields.length || !values.some(Boolean) ||
        fields.some((field,index) => !validValue(field, values[index]))))
      throw Error("INVALID_RECORD");
    const payload = values ? JSON.stringify(values) : null;
    const previous = db.prepare("SELECT revision,payload FROM build_records WHERE collection=? AND id=?")
      .get(collection, id);
    if (previous?.revision === revision + 1 && previous.payload === payload)
      return { id, revision: previous.revision };
    if (!previous && !revision && values) {
      if (db.prepare("SELECT count(*) AS n FROM build_records WHERE collection=? AND payload IS NOT NULL")
          .get(collection).n >= 500) throw Error("COLLECTION_FULL");
      db.prepare("INSERT INTO build_records(collection,id,revision,payload,updated) VALUES(?,?,1,?,?)")
        .run(collection, id, payload, Date.now());
    } else {
      const changed = db.prepare(`UPDATE build_records SET payload=?,revision=revision+1,updated=?
        WHERE collection=? AND id=? AND revision=? AND payload IS NOT NULL`)
        .run(payload, Date.now(), collection, id, revision).changes;
      if (!changed) throw Error("RECORD_CHANGED");
    }
    return { id, revision: revision + 1 };
  }
  return { list, save };
}
