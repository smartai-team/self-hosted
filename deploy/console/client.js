// Direct user input to the unmodified local client. No parent messages,
// application tokens, saved history, automatic prompts or clipboard integration.
const el=id=>document.getElementById(id);
const report=text=>{el("notice").textContent=text};
let session="",sequence=0,term;
const post=(path,body=new Uint8Array(),headers={})=>fetch(path,{
  method:"POST",cache:"no-store",credentials:"omit",redirect:"error",
  headers:{"Content-Type":"application/octet-stream","X-Session":session,...headers},body
});
function closePanel(){
  if(session)post("/end").catch(()=>{});
  session="";
  term?.dispose();
  term=null;
  el("end").hidden=true;
  report("Session ended. Start the local command again to reconnect.");
}
el("dismiss").onclick=()=>el("notice-box").close();
el("license").onclick=async()=>{
  const box=el("notice-box");
  try{
    const r=await fetch("/LICENSE",{credentials:"omit",redirect:"error"});
    if(!r.ok)throw Error();
    box.querySelector("pre").textContent=await r.text();
    box.showModal();
  }catch{report("See the xterm.js license in THIRD_PARTY_NOTICES.md.")}
};
el("end").onclick=closePanel;
window.addEventListener("pagehide",closePanel);
el("pair").onclick=async()=>{
  el("pair").hidden=true;
  if(window.parent===window)return report("Open this panel in Smart AI Teams Chat.");
  try{
    const r=await post("/pair");
    if(!r.ok)throw Error();
    const [code,secret]=(await r.text()).split(" ");
    session=secret;
    report("Enter "+code+" in the Terminal window where you started the command.");
    const pending=[];
    term=new Terminal({fontSize:14,scrollback:1000,allowProposedApi:false,theme:{background:"#16171d"}});
    const box=el("screen");
    term.open(box);
    let ready=false;
    term.onData(value=>{
      if(!ready)return;
      if(value.length>16000)return report("Paste skipped. Try fewer than 16,000 characters at a time.");
      if(pending.length>96)return report("Input skipped. Wait for the terminal to catch up and try again.");
      const bytes=new TextEncoder().encode(value);
      for(let i=0;i<bytes.length;i+=1024)pending.push(bytes.slice(i,i+1024));
    });
    while(session){
      const cols=Math.max(32,Math.min(320,Math.floor((box.clientWidth-19)/8.5)));
      const rows=Math.max(8,Math.min(160,Math.floor(box.clientHeight/17)));
      if(term.cols!==cols||term.rows!==rows)term.resize(cols,rows);
      const reply=await post("/screen",ready?pending.shift():undefined,{"X-Sequence":String(sequence++),"X-Rows":String(rows),"X-Cols":String(cols)});
      if(!reply.ok||!session)throw Error();
      if(!ready){
        pending.length=0;
        ready=true;
        report("Claude Code · local session");
        el("end").hidden=false;
        term.focus();
      }
      if(reply.status===200)term.write(new Uint8Array(await reply.arrayBuffer()));
    }
  }catch{closePanel()}
};
