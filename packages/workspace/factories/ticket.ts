import type { FactoryTicketRun } from "./factoryWorkflow.js";

export interface FactoryTicket {
  id: string;
  title: string;
  description: string;
  createdAt: string;
  status: "inbox" | "assigned" | "in_progress" | "review" | "needs_approval" | "done" | "blocked";
  storyPoints: number | null;
  requiresApproval: boolean;
  checklist?: { text: string; completed: boolean }[];
  factoryIds?: string[];
  factoryRun?: FactoryTicketRun;
}

export type FactoryTicketPatch = Partial<Pick<FactoryTicket, "status" | "factoryIds" | "factoryRun">>;
