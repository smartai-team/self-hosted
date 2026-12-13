import { test } from "node:test";
import assert from "node:assert/strict";
import { mkdtemp, rm } from "node:fs/promises";
import { once } from "node:events";
import { randomUUID } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openWorkspace } from "./store.mjs";
import { startWorkspace } from "./server.mjs";
import { buildForm, buildRecords } from "./build-records.mjs";
import { revision } from "./build.mjs";

const source = `<html><!-- SAT_FORM {"title":"Intake","fields":[
  {"label":"Address","type":"email","required":true},
  {"label":"Start","type":"date","required":false}
]} --></html>`;
async function fixture(t) {
  const dir = await mkdtemp(join(tmpdir(),"sat-build-records-"));
  const ws = openWorkspace(dir);
  let closed = false;
  const close = () => { if (!closed) ws.close(); closed = true; };
  t.after(async () => {
    close();
    await rm(dir,{force:true,recursive:true});
  });
  ws.select("lightweight",0);
  function page(html = source, parent, feature = "build") {
    const id = randomUUID();
    ws.admit(id, feature, "Test brief", parent ? revision(ws,parent,true) : null);
    ws.db.prepare("UPDATE runs SET status='complete',result=? WHERE id=?").run(html,id);
    return ws.get(id);
  }
  return { ws, dir, page, close };
}
const entry = build => ({build, id:randomUUID(),revision:0,values:["test@example.com","2028-02-29"]});

test("owner records stay tied to the original schema across branches and reloads", async t => {
  const {ws,page,dir,close} = await fixture(t);
  const records = buildRecords(ws);
  const original = page();
  const revised = page("<html>Updated</html>",original);
  const branch = page(source.replace("Address","Something else"),revised);
  const separate = page();
  assert.equal(buildForm(ws,branch).collection,original.id);
  assert.equal(buildForm(ws,branch).fields[0].label,"Address");
  assert.equal(buildForm(ws,branch).inherited,true);
  const create = entry(original.id);
  assert.equal(records.save(create).revision,1);
  assert.equal(records.save(create).revision,1);
  assert.deepEqual(records.list(separate.id).records,[]);
  const edit = {...create,build:branch.id,revision:1,values:["next@example.com",""]};
  assert.equal(records.save(edit).revision,2);
  assert.throws(()=>records.save({...edit,values:create.values}),/RECORD_CHANGED/);
  close();
  const reopened = openWorkspace(dir);
  try {
    const saved = buildRecords(reopened);
    assert.deepEqual(saved.list(revised.id).records[0].values,edit.values);
    assert.equal(saved.save({...create,revision:2,values:null}).revision,3);
    assert.equal(saved.save({...create,revision:2,values:null}).revision,3);
    assert.throws(()=>saved.save(create),/RECORD_CHANGED/);
    assert.throws(()=>saved.save({...edit,revision:3}),/RECORD_CHANGED/);
    assert.equal(saved.list(branch.id).records.length,0);
    assert.equal(reopened.db.prepare("SELECT payload FROM build_records").get().payload,null);
  } finally { reopened.close(); }
});

test("schema and value validation, branch isolation and stable pagination", async t => {
  const { ws,page } = await fixture(t);
  const records = buildRecords(ws);
  const invalid = [
    source.replace("Address","Password"), source.replace("Address","<script>"),
    source.replace("email","file"), source.replace("Start","Address"), source+source,
    source.replace('"title":','"url":"https://example.com","title":'),
  ];
  for (const html of invalid) assert.equal(buildForm(ws,page(html)).error,"INVALID_FORM");
  const plain = page("<html>No form</html>");
  const chat = page(source,null,"chat");
  for (const run of [plain,chat,page(invalid[0])])
    assert.throws(()=>records.save(entry(run.id)),/FORM_UNAVAILABLE/);
  const first = page(source,plain), second = page(source,plain);
  const row = entry(first.id);
  for (const values of [[],["",""],["noemail",""],["ok@example.com","2026-02-29"],[1,2]])
    assert.throws(()=>records.save({...row,values}),/INVALID_RECORD/);
  assert.throws(()=>records.save({...row,collection:second.id}), /INVALID_RECORD/);
  for (let i=0; i<22; i++) records.save(entry(first.id));
  const start = records.list(first.id);
  assert.equal(start.records.length,20);
  records.save(entry(first.id));
  assert.equal(records.list(first.id,start.next).records.length,2);
  assert.equal(records.list(second.id).records.length,0);
});

test("record endpoints require the owner and reject cross-site writes", async t => {
  const { page,dir,close } = await fixture(t);
  const original = page();
  close();
  const token = randomUUID();
  const server = startWorkspace({PORT:"0",SAT_DATA_DIR:dir,SAT_OWNER_TOKEN:token});
  await once(server,"listening");
  const base = "http://127.0.0.1:" + server.address().port;
  const url = base + "/api/build/records?build=" + original.id;
  const authorization = "Basic " + Buffer.from("owner:"+token).toString("base64");
  const headers = {authorization,"content-type":"application/json"};
  const body = JSON.stringify(entry(original.id));
  try {
    assert.equal((await fetch(url)).status,401);
    assert.equal((await fetch(url,{method:"POST",body})).status,401);
    assert.equal((await fetch(url,{method:"POST",headers:{...headers,origin:"https://invalid.example"},body})).status,403);
    assert.equal((await fetch(url,{method:"POST",headers,body})).status,200);
    assert.equal((await (await fetch(url,{headers})).json()).records.length,1);
    for (const suffix of ["","/source","/preview"]) {
      const result = await fetch(base+"/api/runs/"+original.id+suffix,{headers});
      assert.doesNotMatch(await result.text(),/test@example.com/);
    }
  } finally { await new Promise(resolve=>server.close(resolve)); }
});
