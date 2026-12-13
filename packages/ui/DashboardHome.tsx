import { TaskActivityIcon } from "./TaskActivityIcon"
import { DailyTokens } from "./DailyTokens"
import { useEffect, useRef, useState } from "react"
import { DISPLAY_COLUMNS } from "./lib/taskBoardDisplayColumns"

export type Entry = { id:string; name:string; kind:string; status:string; dueAt?:string; completedAt?:string }
const groups = DISPLAY_COLUMNS.filter(column=>column.displayKey!=="done").map(column=>({
  label:column.label,
  color:({to_do:"primary",blocked:"danger",in_progress:"warning",review:"primary",needs_approval:"success"} as Record<string,string>)[column.displayKey],
  statuses:[column.displayKey==="to_do"?"open":column.displayKey==="in_progress"?"doing":column.displayKey]
}))
const ticket = (task:Entry) => "/tasks?task="+encodeURIComponent(task.id)
const week = 7*86400000
const due = (entry:Entry) => entry.dueAt ? Date.parse(entry.dueAt) : Infinity

function Tickets({group,items,close}:{group:typeof groups[number];items:Entry[];close:()=>void}) {
  const dialog=useRef<HTMLDialogElement>(null)
  useEffect(()=>{
    const el=dialog.current!
    el.showModal()
    return ()=>el.close()
  },[])
  return <dialog ref={dialog} aria-label={group.label} onClose={close} className="max-h-[80dvh] overflow-y-auto">
    <div className="flex items-center justify-between"><strong>{group.label} · {items.length}</strong><button onClick={()=>dialog.current?.close()}>Close</button></div>
    {group.statuses.map(status=>{
      const list=items.filter(t=>t.status===status)
      return list.length>0 && <div key={status}>
        {group.statuses.length>1 && <h3>{DISPLAY_COLUMNS.find(c=>c.displayKey===status)?.label}</h3>}
        {list.map(t=><a className="sat-row" key={t.id} href={ticket(t)}><span className="flex items-center gap-3"><TaskActivityIcon status={t.status}/>{t.name}</span></a>)}
      </div>
    })}
  </dialog>
}

export function DashboardHome({entries,dailyTokens,activeDelegations}:{activeDelegations:{id:string;name:string;role:string}[];entries:Entry[];dailyTokens:{day:string,tokens:number}[]}) {
  const [now,setNow]=useState(Date.now)
  const [selected,select]=useState<string>()
  const [active,choose]=useState<string>()
  useEffect(()=>{const timer=setInterval(()=>setNow(Date.now()),60000);return ()=>clearInterval(timer)},[])
  const tasks=entries.filter(t=>t.kind==="task")
  const agents=entries.filter(t=>t.kind==="delegation").sort((a,b)=>Number(activeDelegations.some(d=>d.name===b.name))-Number(activeDelegations.some(d=>d.name===a.name)))
  const artifacts=entries.filter(t=>t.kind==="artifact")
  const open=tasks.filter(t=>t.status!=="done")
  const completed=tasks.filter(t=>t.status==="done")
  const ages=completed.map(t=>now-Date.parse(t.completedAt??""))
  const undated=ages.filter(a=>!Number.isFinite(a)||a<0).length
  const attention=open.filter(t=>["blocked","needs_approval"].includes(t.status)||due(t)<now).sort((a,b)=>due(a)-due(b))
  const index=Math.max(0,attention.findIndex(t=>t.id===active))
  const task=attention[index]
  const running=open.filter(t=>t.status==="doing")
  const live=activeDelegations[0]
  const roles=live?.role ? ["Main", live.role] : []
  const columns=groups.map(g=>({...g,items:open.filter(t=>g.statuses.includes(t.status))})).filter(g=>g.items.length)
  const current=columns.find(g=>g.label===selected)
  return <div className="sat-home">
    {!task && (!!tasks.length || live) && <section className="sat-decision" style={{background:"linear-gradient(115deg,color-mix(in srgb,var(--atelier-success) 14%,var(--atelier-surface)),var(--atelier-surface-muted))"}}>
      <strong>Happening now</strong>
      <div className="flex items-center gap-3 mt-3">
        <div aria-hidden className="flex">{(roles.length?roles:[running.length?"▶":"✓"]).slice(0,3).map((name,i)=>
          <span key={i} className="grid place-items-center w-10 h-10 rounded-full" style={{marginLeft:i?-8:0,backgroundColor:"var(--atelier-"+["primary","success","warning"][i]+")",color:"white"}}>{name[0].toUpperCase()}</span>)}</div>
        <div className="min-w-0 break-words">
          {live ? <><div>{roles.join(" → ")}</div><h3><a href={"/?run="+encodeURIComponent(live.id)}>{live.name||"Delegation in progress"}</a></h3></>
            : running.length ? <><div>{running.length} in progress</div><h3><a href={ticket(running[0])}>{running[0].name}</a></h3></>
            : <span>No tasks in progress</span>}
        </div>
      </div>
    </section>}
    {task && <section className="sat-decision">
      <div className="flex items-center justify-between gap-2"><strong>Needs your attention</strong>
        {attention.length>1 && <div className="flex items-center gap-2 text-sm">
          <button aria-label="Previous task" onClick={()=>choose(attention[(index+attention.length-1)%attention.length].id)}>‹</button>
          {index+1} of {attention.length}
          <button aria-label="Next task" onClick={()=>choose(attention[(index+1)%attention.length].id)}>›</button>
        </div>}
      </div>
      <div aria-live="polite">
        <p>{[task.status==="blocked"&&"Blocked",task.status==="needs_approval"&&"Approval",due(task)<now&&"Overdue"].filter(Boolean).join(" · ")}</p>
        <h3>{task.name}</h3>
        {task.dueAt && <small>Due {new Date(task.dueAt).toLocaleString()}</small>}
        <a className="sat-open" href={ticket(task)}>Open task →</a>
      </div>
    </section>}
    {!tasks.length && !live ? <section className="sat-decision"><h3>Give your team a first task</h3><a className="sat-open" href="/tasks?new=1">Create a task</a></section> :
      <>
        <section aria-label="Current workload">
          <div className="flex items-center gap-3"><b>{open.length}</b> Open tasks <a className="ml-auto text-sm" href="/tasks">View tasks</a></div>
          <div className="flex gap-0.5">{columns.map(g=><button className="py-3 min-w-1" key={g.label} aria-label={"Show "+g.label+" tasks"} aria-haspopup="dialog" style={{flex:g.items.length}} onClick={()=>select(g.label)}>
            <span className="block h-2" style={{backgroundColor:"var(--atelier-"+g.color+")"}}/>
          </button>)}</div>
          <div className="flex flex-wrap gap-x-5 gap-y-2 text-sm">{columns.map(g=>
            <button key={g.label} aria-haspopup="dialog" className="flex items-center gap-2 py-1" onClick={()=>select(g.label)}>
              <span className="w-2 h-2 rounded-full" style={{backgroundColor:"var(--atelier-"+g.color+")"}}/>{g.label} <strong>{g.items.length}</strong>
            </button>)}</div>
          {current && <Tickets group={current} items={current.items} close={()=>select(undefined)}/>}
        </section>
        <section className="sat-week">
          <b>{ages.filter(a=>a>=0&&a<week).length}</b><div>Completed tasks<small>Last 7 days</small></div>
          <div className="ml-auto text-right"><strong>{ages.filter(a=>a>=week&&a<2*week).length}</strong><small>Last week</small></div>
          {undated>0&&<small className="w-full">{undated} without a completion date excluded</small>}
        </section>
      </>}
    <DailyTokens series={dailyTokens}/>
    {!!agents.length && <details open><summary>Your team · {agents.length}</summary>{agents.map(t=><a className="sat-row" key={t.id} href="/agents">{t.name}</a>)}</details>}
    {!!tasks.length && <details><summary>Recent tasks</summary>{tasks.slice(0,10).map(t=><a className="sat-row" href={ticket(t)} key={t.id}><span className="flex items-center gap-3"><TaskActivityIcon status={t.status}/><span>{t.name}<small className="block">{t.status==="done"?"Done":groups.find(g=>g.statuses.includes(t.status))?.label??t.status}</small></span></span></a>)}</details>}
    {!!artifacts.length && <details><summary>Artifacts · {artifacts.length}</summary>{artifacts.slice(0,5).map(t=><a className="sat-row" href="/artifacts" key={t.id}>{t.name}</a>)}</details>}
  </div>
}
