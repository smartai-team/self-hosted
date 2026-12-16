import { DashboardHome, type Entry } from "./DashboardHome"
import { useEffect, useState, useSyncExternalStore } from "react"
import { createRoot } from "react-dom/client"
import { UiButton, PillDropdownSelect } from "./components/ui"
import * as Nav from "./components/navigation"
import {bootstrapGlobalDesignSystem, setGlobalDesignSystem,COLOR_PRESET_OPTIONS,FONT_PRESET_OPTIONS} from "./lib/designSystem"
const design=bootstrapGlobalDesignSystem()
const root=document.documentElement
const themeKey="mc.theme.v1"
const sidebarKey="mc.desktopSidebar.expanded.v1"
const path=location.pathname
const active=path==="/" ? "/chat" : path
type Mode = "system" | "light" | "dark"
const os = matchMedia("(prefers-color-scheme: dark)")
const readMode = (value: string | null): Mode => value === "dark" || value === "light" ? value : "system"
let preference = readMode(localStorage.getItem(themeKey))
const subscribers = new Set<() => void>()
const subscribe = (listener: () => void) => {
 subscribers.add(listener)
 return () => subscribers.delete(listener)
}
function updateTheme() {
 const resolved = preference === "system" ? (os.matches ? "dark" : "light") : preference
 root.dataset.theme = resolved
 for (const listener of subscribers) listener()
}
function chooseTheme(mode: Mode) {
 preference = mode
 if (mode === "system") localStorage.removeItem(themeKey)
 else localStorage.setItem(themeKey, mode)
 updateTheme()
}
os.addEventListener("change", updateTheme)
window.addEventListener("storage", event => {
 if (event.key === themeKey || event.key === null) {
  preference = readMode(localStorage.getItem(themeKey))
  updateTheme()
 }
})
// The installer runs on a temporary loopback port. Carry only the appearance choice.
const handoff = path === "/chat" && /^#sat-theme=(light|dark|system)$/.exec(location.hash)
if (handoff) {
 history.replaceState(history.state, "", path + location.search)
 chooseTheme(readMode(handoff[1]))
} else updateTheme()
const pages=[
 ["Dashboard","dashboard",Nav.DashboardNavIcon],
 ["Agents","agents",Nav.AgentsNavIcon],
 ["Chat","chat",Nav.ChatNavIcon],
 ["Tasks","tasks",TasksIcon],
 ["Factories","factories",Nav.FactoryNavIcon],
 ["Build","build",Nav.BuildNavIcon],
 ["Imagine","imagine",Nav.ImagineNavIcon],
 ["Artifacts","artifacts",Nav.ArtifactsNavIcon],
 ["Automations","automations",Nav.WorkflowsNavIcon],
 ["Workflows","workflows",Nav.WorkflowsNavIcon],
 ["Pulses","pulses",Pulse],
 ["Skills","skills",Nav.SkillsNavIcon],
 ["Connectors","connectors",Plug],
 ["Agent Computer","computer",Screen],
 ["Work & automations","operations",Nav.WorkflowsNavIcon],
 ["Settings","settings",Gear]
] as const
function Glyph({d}:{d:string}){return <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={d}/></svg>}
function Pulse(){return <Glyph d="M2 12H7L10 4L14 20L17 12H22"/>}
function Plug(){return <Glyph d="M8 3V8M16 3V8M5 8H19V11A7 7 0 0 1 5 11ZM12 18V22"/>}
function Screen(){return <Glyph d="M3 4H21V17H3ZM12 17V21M7 21H17"/>}
function Gear(){return <Glyph d="M2 7H9M15 7H22M2 17H5M11 17H22M9 7A3 3 0 1 0 15 7A3 3 0 1 0 9 7M5 17A3 3 0 1 0 11 17A3 3 0 1 0 5 17"/>}
const factoryKey="sat.factories.sidebar"
function Navigation(){
 const [factory,setFactory]=useState(localStorage.getItem(factoryKey)??"tasks")
 useEffect(()=>{
   const sync=()=>setFactory(localStorage.getItem(factoryKey)??"tasks")
   window.addEventListener("sat:navigation",sync)
   return ()=>window.removeEventListener("sat:navigation",sync)
 },[])
 const ordered=pages.filter(([,key])=>String(key)!=="factories")
 const item=pages.find(([,key])=>key==="factories")!
 if(factory!=="hidden")ordered.splice(ordered.findIndex(([,key])=>key===factory)+1,0,item)
 const [expanded,setExpanded]=useState(localStorage.getItem(sidebarKey)!=="0")
 const [open,setOpen]=useState(false)
 const night = useSyncExternalStore(subscribe, () => root.dataset.theme === "dark")
 const navClass=Nav.sidebar(expanded,night,"")
 useEffect(()=>{
  root.dataset.compact=String(!expanded);localStorage.setItem(sidebarKey,expanded?"1":"0")
 },[expanded])
 useEffect(()=>{const close=(e:KeyboardEvent)=>{if(e.key==="Escape")setOpen(false)}
 window.addEventListener("keydown",close); return ()=>window.removeEventListener("keydown",close)},[])
 const name=pages.find(([,key])=>active==="/"+key)?.[0]??"Smart AI Teams"
 document.title=name+" · Smart AI Teams"
 return <>
 <div className="sat-mobile"><button aria-label="Open menu" aria-expanded={open} onClick={()=>setOpen(true)}><Glyph d="M3 6H21M3 12H21M3 18H21"/></button>{name}</div>
 {open&&<button className="sat-shade" aria-label="Close menu" onClick={()=>setOpen(false)}/>}
 <aside data-mc-sidebar="" className={open?"visible-nav":""}>
 <div className="sat-brand"><img src="/logo.png" alt="" width="36" height="36"/><strong>Smart AI Teams</strong>
 <button aria-label={expanded?"Collapse sidebar":"Expand sidebar"} onClick={()=>{if(matchMedia("(max-width:767px)").matches)setOpen(false);else setExpanded(!expanded)}}>
 <Glyph d="M3 4H21V20H3ZM9 4V20"/></button></div>
 <nav aria-label="Workspace">{ordered.map(([label,key,Icon],idx)=>{
 const current=active==="/"+key||(key==="factories"&&path==="/factory")
 return <div key={key}>{(idx===9||idx===15)&&<hr/>}<a href={"/"+key} title={label} aria-current={current?"page":undefined} aria-label={label} className={navClass(current,key)}>
 <Icon/><span>{label}</span></a></div>})}</nav>
 <div className="sat-user"><b>O</b><span>Owner<small>Self-hosted</small></span><button aria-label="Switch theme" title={night?"Switch to light mode":"Switch to dark mode"} onClick={()=>chooseTheme(night?"light":"dark")}><Glyph d="M20 14A9 9 0 0 1 10 3A9 9 0 1 0 20 14Z"/></button></div>
 </aside></>
}
function Appearance(){
 const mode = useSyncExternalStore(subscribe, () => preference)
 const [palette,choose]=useState<string>(design.colorPresetId)
 const [font,type]=useState<string>(design.fontPresetId)
 return <section><h2>Appearance</h2>
 <label>Theme
   <select aria-label="Theme" value={mode} onChange={e=>chooseTheme(readMode(e.target.value))}>
     <option value="system">System</option><option value="light">Light</option><option value="dark">Dark</option>
   </select>
 </label>
 <div className="sat-options">
 <PillDropdownSelect placement="auto" keyboardNavigation aria-label="Color preset" value={palette} onChange={v=>choose(setGlobalDesignSystem({colorPresetId:v as typeof design.colorPresetId}).colorPresetId)} options={COLOR_PRESET_OPTIONS.map(({id,label})=>({value:id,label}))}/>
 <PillDropdownSelect placement="auto" keyboardNavigation aria-label="Typography" value={font} onChange={v=>type(setGlobalDesignSystem({fontPresetId:v as typeof design.fontPresetId}).fontPresetId)} options={FONT_PRESET_OPTIONS.map(({id,label})=>({value:id,label}))}/>
 </div>
 <label>Factories in sidebar
   <select defaultValue={localStorage.getItem(factoryKey)??"tasks"} onChange={e=>{
     localStorage.setItem(factoryKey,e.target.value);window.dispatchEvent(new Event("sat:navigation"))
   }}>
     <option value="hidden">Hidden</option><option value="first">First</option>
     {pages.filter(([,key])=>key!=="factories").map(([label,key])=><option key={key} value={key}>After {label}</option>)}
   </select>
 </label></section>
}
type Data={runs:{id:string,prompt:string,status:string,feature:string}[],entries:Entry[],activeDelegations:{id:string;name:string;role:string}[],dailyTokens:{day:string,tokens:number}[],schedules:unknown[],runtime:string}
function Dashboard(){
 const [data,set]=useState<Data>()
 const [failed,fail]=useState(false)
 useEffect(()=>{Promise.all(["workspace","operations"].map(async key=>{
 const r=await fetch("/api/"+key);if(!r.ok)throw Error();return r.json()
 })).then(([workspace,operations])=>set({...workspace,...operations})).catch(()=>fail(true))},[])
 useEffect(()=>{
   if(!data?.activeDelegations.length)return
   const controller = new AbortController()
   const timer = setTimeout(async()=>{
     try {
       const r=await fetch("/api/operations",{signal:controller.signal})
       if(!r.ok)throw Error()
       const next=await r.json()
       set(old=>old && {...old,...next})
     }catch{
       if(!controller.signal.aborted)set(old=>old && {...old,activeDelegations:[]})
     }
   },15000)
   return ()=>{clearTimeout(timer);controller.abort()}
 },[data])
 if(failed)return <p role="alert">Unable to load the workspace. Reload to try again.</p>
 if(!data||!data.runtime)return null
 return <><h1>Dashboard</h1><DashboardHome entries={data.entries} dailyTokens={data.dailyTokens} activeDelegations={data.activeDelegations}/>
 <details className="mt-6"><summary className="cursor-pointer font-semibold">Automations and recent runs</summary>
 <a className="sat-row" href="/automations">{data.schedules.length} active schedules</a>
 {data.runs.slice(0,8).map(r=><a key={r.id} className="sat-row" href={"/?run="+encodeURIComponent(r.id)}>{r.prompt}<small>{r.feature} · {r.status}</small></a>)}</details></>
}
function mount(id:string,content:React.ReactNode){const element=document.getElementById(id);if(element)createRoot(element).render(content)}
mount("navigation",<Navigation/>)
if(path==="/settings") mount("appearance",<Appearance/>)
if(path==="/dashboard") mount("overview",<Dashboard/>)
mount("run-button",<UiButton variant="primary" id="submit" type="submit">Run</UiButton>)

import {DISPLAY_COLUMNS,taskColumnAccentClassName} from "./lib/taskBoardDisplayColumns"
type Task={id:string,revision:number,kind:"task",name:string,body:string,status:string,completedAt?:string}
function localStatus(key:string){return key==="to_do"?"open":key==="in_progress"?"doing":key}
function Tasks(){
 const [items,setItems]=useState<Task[]>([])
 const [error,setError]=useState("")
 const [busy,setBusy]=useState(false)
 const [query,setQuery]=useState("")
 const [epoch,refresh]=useState(0)
 useEffect(()=>{
  const changed=()=>refresh(n=>n+1)
  window.addEventListener("sat:refresh-tasks",changed)
  const ctrl=new AbortController()
  fetch("/api/operations",{signal:ctrl.signal}).then(async res=>{
    if(!res.ok)throw Error()
    const data=await res.json()
    if(!ctrl.signal.aborted){
      const rows=data.entries.filter((e:Task)=>e.kind==="task")
      setItems(rows)
      const params=new URLSearchParams(location.search)
      const target=rows.find((t:Task)=>t.id===params.get("task"))
      if(target||params.get("new")==="1"){
        history.replaceState(null,"","/tasks")
        edit(target??{})
      }
    }
  }).catch(()=>{if(!ctrl.signal.aborted)setError("Couldn't load tasks. Reload the workspace.")})
  return ()=>{ctrl.abort();window.removeEventListener("sat:refresh-tasks",changed)}
 },[epoch])
 function edit(detail:Partial<Task>){window.dispatchEvent(new CustomEvent("sat:task-form",{detail}))}
 async function update(task:Task,status?:string){
  if(busy||task.status===status)return
  if(!status&&!await ask("Delete "+task.name+"?"))return
  setBusy(true);setError("")
  try{
   const {id,revision,completedAt,...value}=task
   const res=await fetch("/api/operations/"+(status?"save":"delete"),{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({id,revision,value:status?{...value,status}:undefined})})
   if(!res.ok)throw Error()
  }catch{setError("Could not confirm the change. Check the current task before retrying.")}
  finally{refresh(n=>n+1);setBusy(false)}
 }
 return <>
 <div className="task-tools"><input aria-label="Search tasks" placeholder="Search tasks" value={query} onChange={e=>setQuery(e.target.value)}/>
 <UiButton variant="primary" onClick={()=>edit({})}>New task</UiButton></div>
 {error&&<p role="alert">{error}</p>}
 <div className="task-columns">{DISPLAY_COLUMNS.map(column=>{
   const status=localStatus(column.displayKey)
   const filtered=items.filter(t=>t.status===status&&[t.name,t.body].join(" ").toLocaleLowerCase().includes(query.toLocaleLowerCase()))
   return <section key={status} aria-label={column.label} onDragOver={e=>e.preventDefault()} onDrop={e=>{
    e.preventDefault();const task=items.find(t=>t.id===e.dataTransfer.getData("application/x-sat-task"))
    if(task)void update(task,status)
   }}>
    <h2><span className={taskColumnAccentClassName(column.displayKey)}/>{column.label} <small>{filtered.length}</small></h2>
    {filtered.map(task=><article key={task.id} draggable={!busy} onDragStart={e=>e.dataTransfer.setData("application/x-sat-task",task.id)}>
      <h3>{task.name}</h3>{task.body&&<p>{task.body}</p>}
      <PillDropdownSelect placement="auto" keyboardNavigation aria-label={"Move "+task.name} value={status} size="sm" disabled={busy}
        options={DISPLAY_COLUMNS.map(c=>({value:localStatus(c.displayKey),label:c.label}))} onChange={v=>void update(task,v)}/>
      <div className="task-tools"><UiButton size="sm" onClick={()=>edit(task)}>Edit</UiButton>
      <UiButton size="sm" onClick={()=>void update(task)}>Delete</UiButton></div>
    </article>)}
    <button className="add-task" onClick={()=>edit({status})}>＋ Add task</button>
   </section>
 })}</div>
 </>
}
if(path==="/tasks")mount("board",<Tasks/>)

// WKWebView does not present window.confirm without a native delegate.
function ask(message:string):Promise<boolean>{
 return new Promise(resolve=>{
  const dialog=document.createElement("dialog")
  dialog.setAttribute("aria-label","Confirm change")
  const description=document.createElement("p")
  description.textContent=message
  dialog.append(description)
  for (const label of ["Cancel","Confirm"]) {
   const button=document.createElement("button")
   button.type="button"
   button.textContent=label
   button.onclick=()=>dialog.close(label)
   dialog.append(button)
  }
  dialog.onclose=()=>{dialog.remove();resolve(dialog.returnValue==="Confirm")}
  document.querySelector("main")!.append(dialog)
  dialog.showModal()
 })
}
Object.assign(window,{satConfirm:ask})

import {TasksIcon} from "./components/TasksIcon"
import {ImagineCreateTitle} from "./components/ImagineCreateTitle"
if(path==="/imagine")mount("creation-title",<ImagineCreateTitle active mode="image"/>)

type Step={name:string,agent:string,instructions:string,agentModel?:string}
type AgentOptions={models:{id:string,label:string}[],agents:(Step & {id:string})[]}
function StepEditor(){
 const blank=()=>({name:"",agent:"",instructions:""})
 const [steps,replace]=useState<Step[]>([blank()])
 const readOptions=():AgentOptions=>(window as any).satAgentOptions||{models:[],agents:[]}
 const [options,setOptions]=useState(readOptions)
 useEffect(()=>{
   const load=()=>setOptions(readOptions())
   window.addEventListener("sat:agent-options",load)
   load()
   return ()=>window.removeEventListener("sat:agent-options",load)
 },[])
 const [active,select]=useState(0)
 function change(next:Step[],index:number){
  replace(next);select(index)
  const data=document.getElementById("steps-json") as HTMLInputElement
  data.value=JSON.stringify(next)
 }
 useEffect(()=>{
  const load=(e:Event)=>change((e as CustomEvent).detail??[blank()],0)
  const initial=(document.getElementById("steps-json") as HTMLInputElement).value
  if(initial&&JSON.parse(initial).length)change(JSON.parse(initial),0)
  window.addEventListener("sat:steps",load)
  return ()=>window.removeEventListener("sat:steps",load)
 },[])
 const step=steps[active]
 function field(key:keyof Step){return {value:step[key],onChange:(e:React.ChangeEvent<HTMLInputElement|HTMLTextAreaElement>)=>change(steps.map((s,i)=>i===active?{...s,[key]:e.target.value}:s),active)}}
 function move(to:number){
  const copy=[...steps];copy.splice(active,1);copy.splice(to,0,step);change(copy,to)
 }
 return <div className="sf-flow-scroll">
  <ol className="sf-runtime-flow" aria-label="Steps">{steps.map((s,i)=><li key={i} data-active={i===active}>
  <button className="sf-flow-node" type="button" aria-pressed={i===active} onClick={()=>select(i)}>
   <span className="sf-flow-node-icon">{i+1}</span><strong>{s.name||"Name this step"}</strong>
   <small>{s.agent?"@"+s.agent:"Assign a role"}</small>
  </button>{i<steps.length-1&&<span className="sf-flow-arrow">→</span>}</li>)}</ol>
  <div className="step-tools">
   <UiButton type="button" size="sm" disabled={steps.length===8} onClick={()=>change([...steps,blank()],steps.length)}>Add step</UiButton>
   <UiButton type="button" size="sm" disabled={!active} onClick={()=>move(active-1)}>Move earlier</UiButton>
   <UiButton type="button" size="sm" disabled={active===steps.length-1} onClick={()=>move(active+1)}>Move later</UiButton>
   <UiButton type="button" size="sm" disabled={steps.length===1} onClick={async()=>{
    if(await ask("Remove this step from the draft?"))change(steps.filter((_,i)=>i!==active),Math.max(0,active-1))
   }}>Remove step</UiButton>
  </div>
  <label>Step name<input required maxLength={64} {...field("name")}/></label>
  <label>Agent role<input required maxLength={64} pattern={"[a-z0-9][a-z0-9_\\-]*"} placeholder="researcher" {...field("agent")}/></label>
  {options.agents.length>0&&<label>Copy a saved agent’s role and model
   <select value="" onChange={e=>{
    const choice=options.agents.find(a=>a.id===e.target.value)
    if(choice)change(steps.map((s,i)=>i===active?{...s,agent:choice.agent,agentModel:choice.agentModel}:s),active)
   }}><option value="">Choose an agent…</option>{options.agents.map(a=><option key={a.id} value={a.id}>{a.name} · {options.models.find(m=>m.id===a.agentModel)?.label||(a.agentModel?"Unavailable":"Workspace default")}</option>)}</select>
  </label>}
  <label>Provider and model
   <select id="step-model" aria-describedby="step-model-note" value={step.agentModel||""} onChange={e=>change(steps.map((s,i)=>i===active?{...s,agentModel:e.target.value||undefined}:s),active)}>
    <option value="">Workspace default</option>
    {step.agentModel&&!options.models.some(m=>m.id===step.agentModel)&&<option value={step.agentModel}>{step.agentModel} · unavailable</option>}
    {options.models.map(m=><option key={m.id} value={m.id}>{m.label}</option>)}
   </select>
  </label>
  <small id="step-model-note">Selected models use Lightweight. Providers may receive the brief, instructions and previous results. Factory intake and review use the workspace default. API usage is billed separately.</small>
  <label>Step instructions<textarea required rows={4} maxLength={2500} {...field("instructions")}/></label>
 </div>
}
if(["/factories","/workflows","/automations","/operations"].includes(path)) mount("steps",<StepEditor/>)

type Integration={id:string,title:string,category:string,status:"configured"|"connected"|"authorize"|"setup"}
function Connectors(){
 const [list,setList]=useState<Integration[]>([])
 const [term,search]=useState("")
 const [error,report]=useState("")
 const [busy,setBusy]=useState(false)
 useEffect(()=>{fetch("/api/connectors").then(r=>{if(!r.ok)throw Error();return r.json()}).then(setList).catch(()=>report("Check the connector configuration on your server."))},[])
 async function link(id:string,remove=false){
   if(remove&&!await ask("Remove the saved credentials? Scheduled reads will stop working. Revoke access at your provider as well."))return
   setBusy(true)
   try{
    const r=await fetch("/api/oauth/"+(remove?"disconnect":"begin"),{method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify({id})})
    if(!r.ok)throw Error()
    if(remove)location.reload()
    else location.assign((await r.json()).url)
   }catch{report("Open Connectors in your browser at the configured HTTPS address and try again.");setBusy(false)}
 }
 const matches=list.filter(c=>(c.title+" "+c.category+" "+c.id).toLowerCase().includes(term.toLowerCase())).sort((a,b)=>Number(a.status==="setup")-Number(b.status==="setup")||a.title.localeCompare(b.title))
 return <section>
 <p>Manage OAuth in a web browser. Only configured read endpoints can run. Your AI provider receives the returned data.</p>
 <input type="search" aria-label="Search connectors" placeholder="Find a connector" value={term} onChange={e=>search(e.target.value)}/>
 {error&&<p role="alert">{error}</p>}
 <div className="connection-list">{matches.map(row=><div key={row.id}>
  <span>{row.title}<small>{row.category} · {row.id}</small></span>
  {row.status==="authorize"?<UiButton disabled={busy} onClick={()=>link(row.id)}>Connect</UiButton>:row.status==="setup"?<small>Server setup required</small>:<>
   <UiButton onClick={()=>{
    const name=document.getElementById("name") as HTMLInputElement
    if(name.disabled||document.getElementById("kind")?.hasAttribute("disabled")){report("Finish the current edit first.");return}
    name.value=row.title;(document.getElementById("slug") as HTMLInputElement).value=row.id;name.focus()
   }}>Use</UiButton>
   {row.status==="connected"&&<UiButton disabled={busy} onClick={()=>link(row.id,true)}>Disconnect</UiButton>}
  </>}
 </div>)}</div>
 <small>{matches.length} of {list.length} catalog entries</small></section>
}
if(path==="/connectors")mount("catalog",<Connectors/>)
