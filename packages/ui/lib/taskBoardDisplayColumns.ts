/**
 * Board and list "Status" grouping: one UI column per entry; inbox + assigned map to To Do.
 */
export type TaskColumnStatus =
  | "inbox"
  | "assigned"
  | "in_progress"
  | "review"
  | "needs_approval"
  | "done"
  | "blocked";

export const DISPLAY_COLUMNS: {
  displayKey: string;
  label: string;
  statuses: TaskColumnStatus[];
  defaultStatus: TaskColumnStatus;
}[] = [
  { displayKey: "to_do", label: "To Do", statuses: ["inbox", "assigned"], defaultStatus: "inbox" },
  { displayKey: "blocked", label: "Blocked", statuses: ["blocked"], defaultStatus: "blocked" },
  { displayKey: "in_progress", label: "In progress", statuses: ["in_progress"], defaultStatus: "in_progress" },
  { displayKey: "review", label: "Needs QA", statuses: ["review"], defaultStatus: "review" },
  { displayKey: "needs_approval", label: "Needs Approval", statuses: ["needs_approval"], defaultStatus: "needs_approval" },
  { displayKey: "done", label: "Done", statuses: ["done"], defaultStatus: "done" },
];

export function taskColumnAccentClassName(displayKey: string): string {
  switch (displayKey) {
    case "to_do":
      return "bg-indigo-500";
    case "blocked":
      return "bg-rose-500";
    case "in_progress":
      return "bg-amber-500";
    case "review":
      return "bg-violet-500";
    case "needs_approval":
      return "bg-cyan-500";
    case "done":
      return "bg-emerald-500";
    default:
      return "bg-slate-400";
  }
}

export function taskDisplayColumn(status?: string | null) {
  const key = status === "queued" ? "inbox" : status === "doing" ? "in_progress" : status;
  return DISPLAY_COLUMNS.find(column => column.statuses.some(value => value === key))
    ?? { displayKey: "other", label: key === "cancelled" ? "Cancelled" : "Other" };
}
