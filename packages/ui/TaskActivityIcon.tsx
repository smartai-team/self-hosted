import {taskColumnAccentClassName} from "./lib/taskBoardDisplayColumns"
export function TaskActivityIcon({status}:{status?:string}) {
  const column=status==="open"?"to_do":status==="doing"?"in_progress":status
  return <svg width="10" height="10" viewBox="0 0 10 10" aria-hidden="true"
    className={"shrink-0 rounded-full "+taskColumnAccentClassName(column??"")} />
}
