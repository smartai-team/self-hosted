import { z } from "zod";

export const FactoryIdSchema = z.string().uuid();
export const FactoryIdsSchema = z.array(FactoryIdSchema).max(1);
export const LegacyFactoryIdsSchema = z.array(FactoryIdSchema).max(20)
  .refine(ids => new Set(ids).size === ids.length, "Select each factory once.");

export function assignedFactoryIds(task?: { factoryIds?: string[]; factoryRun?: { factoryId: string } | null } | null): string[] {
  const ids = task?.factoryIds ?? [];
  const previousRun = task?.factoryRun?.factoryId;
  const id = previousRun && ids.includes(previousRun) ? previousRun : ids[0];
  return id ? [id] : [];
}

export const factoryIngestId = "89c935bd-ef77-4a0f-98e0-236a9e3915b4";
export const factoryEvaluateId = "6ecc2752-a0c5-4284-bdec-07c4327d3145";
export const factoryL2ReviewId = "1cdb120e-544b-4d25-bc56-36254c3da1d4";
export const factoryDoneId = "deaf1385-8583-4d87-a2bf-79fe5a975b3c";
const factoryWorkId = "f4f9f0ee-005d-46e2-a248-50991e4385a4";
export const maxFactoryWorkSteps = 8;
export const maxFactoryStoredSteps = maxFactoryWorkSteps + 3;
const maxFactorySteps = maxFactoryStoredSteps + 1;
export const maxFactoryPasses = 3;
export const maxFactoryNameLength = 64;
export const defaultFactoryAgent = "main";

export function isRequiredFactoryStep(id: string) {
  return id === factoryIngestId || id === factoryEvaluateId || id === factoryL2ReviewId || id === factoryDoneId;
}

const AgentId = z.string().regex(/^[a-z0-9][a-z0-9_-]{0,63}$/);
export const FactoryApprovalLevelSchema = z.enum(["l1", "l2", "l3"]);
const FactorySessionContextSchema = z.enum(["fresh", "shared"]);
const Step = z.object({
  id: z.string().uuid(),
  name: z.string().trim().min(1).max(80),
  instructions: z.string().trim().min(1).max(3000),
  agentId: AgentId.nullable(),
  context: FactorySessionContextSchema.optional(),
});

export const FactorySettingsSchema = z.object({
  name: z.string().trim().min(1).max(maxFactoryNameLength),
  objective: z.string().trim().min(1).max(1000),
  approvalLevel: FactoryApprovalLevelSchema.default("l1"),
  // Older workflows store the context once for the whole factory.
  context: FactorySessionContextSchema.default("fresh"),
  shareHandoffs: z.boolean().default(true),
  agentMode: z.enum(["dedicated", "single"]),
  overseerAgentId: AgentId.nullable().optional(),
  agentId: AgentId.nullable(),
  steps: z.array(Step).min(1).max(maxFactorySteps)
    .refine(steps => new Set(steps.map(step => step.id)).size === steps.length, "Step IDs must be unique.")
    .refine(steps => steps.filter(step => !isRequiredFactoryStep(step.id)).length <= maxFactoryWorkSteps,
      "A factory supports up to eight work steps."),
});

export const FactoryCadenceSchema = z.enum(["paused", "hourly", "daily"]);
export const factorySchedules = { hourly: "0 * * * *", daily: "0 9 * * *" } as const;

export const FactoryDefinitionSchema = FactorySettingsSchema.extend({
  id: FactoryIdSchema,
  revision: z.number().int().positive(),
  cadence: FactoryCadenceSchema,
  scheduleState: z.enum(["paused", "active", "syncing", "error"]),
  tickToken: z.string().uuid().nullable(),
  lastTickAt: z.string().datetime().nullable(),
  pendingTickAt: z.string().datetime().nullable().optional(),
  pendingTaskId: z.string().nullable().optional(),
  pendingManualId: z.string().uuid().nullable().optional(),
  lastManualId: z.string().uuid().nullable().optional(),
  lastManualTaskId: z.string().nullable().optional(),
  doneStep: Step.optional(),
  owner: z.string().email(),
  updatedAt: z.string().datetime(),
});
export type FactorySettings = z.infer<typeof FactorySettingsSchema>;
export type FactorySessionContext = z.infer<typeof FactorySessionContextSchema>;
export type FactoryApprovalLevel = z.infer<typeof FactoryApprovalLevelSchema>;
export type FactoryDefinition = z.infer<typeof FactoryDefinitionSchema>;
export type FactoryCadence = z.infer<typeof FactoryCadenceSchema>;
export type FactoryScheduleFence = Pick<FactoryDefinition, "id" | "revision" | "tickToken" | "pendingManualId" | "pendingTickAt">;

export function requiredFactorySteps({ steps, approvalLevel, agentMode, agentId, doneStep, revision }:
  Pick<FactorySettings, "steps" | "approvalLevel" | "agentMode" | "agentId"> & Pick<FactoryDefinition, "doneStep"> &
  Partial<Pick<FactoryDefinition, "revision">>): FactorySettings["steps"] {
  const work = steps.filter(step => !isRequiredFactoryStep(step.id));
  const ingest = steps.find(step => step.id === factoryIngestId);
  const evaluate = steps.find(step => step.id === factoryEvaluateId);
  const review = steps.find(step => step.id === factoryL2ReviewId);
  const done = steps.find(step => step.id === factoryDoneId) ?? doneStep;
  // Stored legacy workflows can have runs bound to a synthesized assignment.
  // Editable settings and new factories resolve missing assignments to Main.
  const legacyAssignment = revision !== undefined;
  const evaluatorId = evaluate ? evaluate.agentId : legacyAssignment ? work.at(-1)?.agentId ?? null : null;
  return [
    {
      id: factoryIngestId, name: "Ingest",
      agentId: ingest ? ingest.agentId : work[0]?.agentId ?? null,
      instructions: ingest?.instructions ?? "Read the workspace ticket. Establish the objective, inputs, and acceptance criteria for the work.",
      ...(ingest?.context ? { context: ingest.context } : {}),
    },
    ...(work.length ? work : [{ id: factoryWorkId, name: "Execute", agentId: null, instructions: "Do the work in the ticket and record the deliverable." }]),
    {
      id: factoryEvaluateId, name: "Evaluate",
      agentId: evaluatorId,
      instructions: evaluate?.instructions ?? "Check the deliverable against the ticket's acceptance criteria and cite the evidence.",
      ...(evaluate?.context ? { context: evaluate.context } : {}),
    },
    ...(approvalLevel === "l2" ? [{
      id: factoryL2ReviewId, name: "L2 Review",
      agentId: review ? review.agentId : legacyAssignment ? (agentMode === "single" ? agentId : evaluatorId) : null,
      instructions: review?.instructions ?? "Review the deliverable and evaluation against the ticket’s acceptance criteria. Approve only if the evidence supports it.",
      ...(review?.context ? { context: review.context } : {}),
    }] : []),
    {
      id: factoryDoneId, name: "Done",
      agentId: done?.agentId ?? null,
      instructions: done?.instructions ?? "Summarize the completed work and note any remaining follow-up.",
      ...(done?.context ? { context: done.context } : {}),
    },
  ];
}

export function matchesFactorySchedule(current: FactoryDefinition | null, expected: FactoryScheduleFence) {
  return current?.id === expected.id && current.revision === expected.revision &&
    current.tickToken === expected.tickToken && (!expected.pendingTickAt || current.pendingTickAt === expected.pendingTickAt) &&
    (expected.pendingManualId
      ? current.pendingManualId === expected.pendingManualId && (current.scheduleState === "active" || current.scheduleState === "paused")
      : !current.pendingManualId && current.scheduleState === "active");
}

export const FactoryStepResultSchema = z.object({
  claimId: z.string().uuid(),
  runId: z.string().uuid(),
  factoryId: FactoryIdSchema,
  stepIndex: z.number().int().min(0).max(maxFactoryStoredSteps - 1),
  outcome: z.enum(["complete", "revise", "blocked"]),
  independentApproval: z.literal(true).optional(),
  evaluated: z.literal(true).optional(),
  stepId: z.string().uuid(),
  name: z.string().max(80),
  agentId: AgentId,
  sessionKey: z.string().max(220),
  finishedAt: z.string().datetime(),
  output: z.string().max(8000),
  handoff: z.string().max(2000).optional(),
});

export type FactoryStepResult = z.infer<typeof FactoryStepResultSchema>;

export const FactoryTicketRunSchema = z.object({
  id: z.string().uuid(),
  factoryId: FactoryIdSchema,
  planKey: z.string().length(64),
  cursor: z.number().int().min(0).max(maxFactoryStoredSteps),
  state: z.enum(["ready", "running", "complete", "needs_attention"]),
  stepStartedAt: z.string().datetime().nullable(),
  claimId: z.string().uuid().nullable(),
  receiptClaimId: z.string().uuid().nullable().optional(),
  completion: z.enum(["automatic", "review"]).optional(),
  finishedAt: z.string().datetime().optional(),
  needsHumanReview: z.literal(true).optional(),
  pass: z.number().int().min(1).max(maxFactoryPasses).optional(),
  revisionRef: z.string().uuid().optional(),
  resultRefs: z.array(z.string().uuid()).max(maxFactoryStoredSteps),
  error: z.enum(["AGENT_RESULT_UNCONFIRMED", "PLAN_CHANGED", "STEP_INTERRUPTED", "AGENT_BLOCKED", "EVALUATION_REJECTED"]).nullable(),
});
export type FactoryTicketRun = z.infer<typeof FactoryTicketRunSchema>;

export function factoryTicketCanRun(ticket: {
  factoryIds?: string[]; factoryRun?: FactoryTicketRun | null; status: string; storyPoints: number | null;
}, factoryId: string) {
  if (!assignedFactoryIds(ticket).includes(factoryId) || ticket.storyPoints == null) return false;
  const run = factoryRunFor(ticket, factoryId);
  return (!run || run.state === "ready" || run.state === "running") &&
    (ticket.status === "inbox" || ticket.status === "assigned" || (ticket.status === "in_progress" && Boolean(ticket.factoryRun)));
}

export function factoryRunFor(ticket: { factoryRun?: FactoryTicketRun | null }, factoryId: string) {
  const run = ticket.factoryRun;
  return run?.factoryId === factoryId ? run : null;
}

export function factoryOverseerAgent(factory: Pick<FactorySettings, "overseerAgentId">) {
  return factory.overseerAgentId ?? defaultFactoryAgent;
}

export function factoryStepAgent(factory: FactorySettings, step: FactorySettings["steps"][number]) {
  if (step.id === factoryIngestId) return factoryOverseerAgent(factory);
  if (step.id === factoryDoneId) return step.agentId;
  const agent = factory.agentMode === "single" && step.id !== factoryL2ReviewId ? factory.agentId : step.agentId;
  return agent ?? defaultFactoryAgent;
}
