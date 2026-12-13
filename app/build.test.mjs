import { test } from "node:test";
import assert from "node:assert/strict";
import { once } from "node:events";
import { randomUUID } from "node:crypto";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { openWorkspace } from "./store.mjs";
import { startWorkspace } from "./server.mjs";
import { previewPage, buildPage, revision } from "./build.mjs";

test("static previews drop navigation and active tags while retaining common styling", async () => {
  const input = `<html><style>p{color:blue}</style><body><meta http-equiv="refresh" content="0;url=bad">
    <link rel="dns-prefetch" href="//bad"><a href="bad" onclick="bad()">x</a>
    <svg><a xlink:href="bad"><path d="M0 0"/></a></svg><p title='a" onclick="bad' class="intro">Hi</p>
    <img src="data:image/png;base64,AA==" onerror="bad"><iframe srcdoc="bad"></iframe></body></html>`;
  const preview = previewPage(input);
  assert.doesNotMatch(preview, /<meta|<link|<iframe| href=|onerror=|onclick="|xlink:/);
  assert.match(preview, /<style>p\{color:blue\}<\/style>/);
  assert.match(preview, /<img src="data:image\/png;base64,AA==">/);
  assert.match(preview, /class="intro">Hi/);
  assert.equal(await buildPage(randomUUID(),input),input);
  await assert.rejects(buildPage(randomUUID(),"no html"), /BUILD_INVALID_HTML/);
  await assert.rejects(buildPage(randomUUID(),"<html>"+"a".repeat(200000)), /BUILD_TOO_LARGE/);
});

test("legacy Builds support branches, replay-safe edits, owner-only source and isolated model revisions", async t => {
  const root = await mkdtemp(join(tmpdir(),"sat-build-"));
  const token = randomUUID(), original = randomUUID(), chat = randomUUID();
  const ws = openWorkspace(root);
  const modelId = "anthropic/claude-sonnet-5-5";
  ws.select("lightweight",0,modelId);
  ws.admit(original,"build","Original");
  ws.admit(chat,"chat","Other");
  ws.db.prepare("UPDATE runs SET status='complete',result=?").run("<html>Initial</html>");
  const unfinished = ws.admit(randomUUID(),"build","In progress",revision(ws,ws.get(original),false)).run;
  ws.select("hermes",1);
  assert.throws(()=>ws.restart(unfinished.id,randomUUID(),"hermes",2),/RUN_NO_LONGER_ELIGIBLE/);
  ws.select("lightweight",2,modelId);
  ws.close();
  const send = globalThis.fetch;
  const calls = [];
  globalThis.fetch = async (_,init) => {
    calls.push(JSON.parse(init.body));
    return Response.json({stop_reason:"end_turn",content:[{type:"text",text:"<html>AI edit</html>"}]});
  };
  let server = startWorkspace({ PORT:"0", SAT_OWNER_TOKEN:token, SAT_DATA_DIR:root, ANTHROPIC_API_KEY:"fixture" });
  t.after(async () => {
    globalThis.fetch = send;
    await new Promise(resolve=>server.close(resolve));
    await rm(root,{recursive:true,force:true});
  });
  await once(server,"listening");
  const origin = "http://127.0.0.1:"+server.address().port;
  const owner = "Basic " + Buffer.from("owner:"+token).toString("base64");
  const request = (path, body) => send(origin+"/api/"+path,{
    headers:{ authorization: owner, "content-type":"application/json" },
    method:body?"POST":"GET", body:body && JSON.stringify(body),
  });
  const save = body=>request("build/source",body);
  const read = async id=>(await request("runs/"+id)).json();
  const first = {id:randomUUID(),buildBase:original,source:"<html><script>ignored()</script>Edited</html>"};
  for (const buildBase of [chat,unfinished.id,randomUUID()])
    assert.equal((await save({...first,buildBase})).status,409);
  assert.equal((await save(first)).status,201);
  assert.equal((await save(first)).status,200);
  assert.equal((await save({...first,source:"<html>different"})).status,409);
  assert.equal((await send(origin+"/api/runs/"+first.id+"/source")).status,401);
  const source = await request("runs/"+first.id+"/source");
  assert.match(source.headers.get("content-disposition"), /attachment.*html\.txt/);
  assert.equal(await source.text(), first.source);
  const preview = await request("runs/"+first.id+"/preview");
  assert.match(preview.headers.get("content-security-policy"), /sandbox; default-src 'none'/);
  assert.doesNotMatch(await preview.text(), /<script/);
  const edit = {id:randomUUID(),feature:"build",buildBase:first.id,prompt:"New title",settingsRevision:3};
  assert.equal((await request("runs",{...edit,feature:"chat"})).status,400);
  assert.equal((await request("runs",{...edit,settingsRevision:1})).status,409);
  assert.equal(calls.length,0);
  assert.equal((await request("runs",edit)).status,202);
  assert.equal((await request("runs",edit)).status,200);
  assert.equal((await request("runs",{...edit,buildBase:original})).status,409);
  assert.equal((await request("runs",{...edit,buildBase:undefined})).status,409);
  assert.equal(calls.length,1);
  assert.equal(calls[0].tools,undefined);
  assert.deepEqual(JSON.parse(calls[0].messages[0].content),{source:first.source,changes:edit.prompt});
  assert.equal((await read(edit.id)).result,"<html>AI edit</html>");
  assert.equal((await save({...first,id:randomUUID(),source:"<html>Branch</html>"})).status,201);
  const base = await read(original);
  assert.deepEqual(base.versions.map(v=>[v.version,v.baseVersion]),[[5,1],[4,3],[3,1],[2,1],[1,null]]);
  assert.equal(base.result,"<html>Initial</html>");
});
