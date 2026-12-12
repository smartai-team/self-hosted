/**
 * Which automation, if any, an agent is running right now.
 *
 * Pulses, crons, workflows, and meetings do not create chat sessions — they run
 * on their own OpenClaw session keys. A connector call from one of those turns
 * arrives at the same internal endpoint as a chat call with no session attached,
 * so without this the write would be glued onto whatever chat thread the agent
 * happened to touch most recently. Same shape as `pulseOriginContext`: set for
 * the duration of the turn, dispose when it ends.
 */

export type AgentAutomationKind = "pulse" | "cron" | "workflow" | "meeting";

export type AgentAutomationTurn = {
  agentId: string;
  kind: AgentAutomationKind;
  /** Human label for the approval card, e.g. "Daily digest". */
  label: string;
  startedAt: number;
  expiresAt: number;
};

const DEFAULT_TTL_MS = 30 * 60 * 1000;
const MAX_ENTRIES = 256;

const byAgentId = new Map<string, AgentAutomationTurn>();

function normalizeAgentId(agentId: string): string {
  return String(agentId || "")
    .trim()
    .replace(/^@+/, "")
    .toLowerCase();
}

function pruneExpired(now = Date.now()): void {
  for (const [agentId, row] of byAgentId) {
    if (row.expiresAt <= now) byAgentId.delete(agentId);
  }
}

/** Cron and pulse dispatch is tagged with strings like "pulse.scheduled". */
export function automationKindFromSource(source: string): AgentAutomationKind | null {
  const value = String(source || "").trim().toLowerCase();
  if (value.startsWith("pulse")) return "pulse";
  if (value.startsWith("cron")) return "cron";
  if (value.startsWith("workflow")) return "workflow";
  if (value.startsWith("meeting")) return "meeting";
  return null;
}

export function beginAgentAutomationTurn(args: {
  agentId: string;
  kind: AgentAutomationKind;
  label?: string | null;
  ttlMs?: number;
}): () => void {
  const agentId = normalizeAgentId(args.agentId);
  if (!agentId) return () => undefined;
  pruneExpired();
  // Pulse dispatch nests inside its own helper, so an inner turn ending must not
  // leave the outer one unmarked while it is still running.
  const previous = byAgentId.get(agentId) || null;
  const now = Date.now();
  const ttlMs = Math.max(60_000, Math.min(6 * 60 * 60 * 1000, Number(args.ttlMs) || DEFAULT_TTL_MS));
  const row: AgentAutomationTurn = {
    agentId,
    kind: args.kind,
    label: String(args.label || "").trim().slice(0, 120),
    startedAt: now,
    expiresAt: now + ttlMs,
  };
  byAgentId.set(agentId, row);
  if (byAgentId.size > MAX_ENTRIES) {
    const oldest = [...byAgentId.values()].sort((a, b) => a.startedAt - b.startedAt)[0];
    if (oldest) byAgentId.delete(oldest.agentId);
  }
  return () => {
    // Only clear our own row: a later turn for the same agent owns it now.
    if (byAgentId.get(agentId) !== row) return;
    if (previous && previous.expiresAt > Date.now()) byAgentId.set(agentId, previous);
    else byAgentId.delete(agentId);
  };
}

export function getAgentAutomationTurn(agentId: string): AgentAutomationTurn | null {
  pruneExpired();
  const key = normalizeAgentId(agentId);
  if (!key) return null;
  const row = byAgentId.get(key);
  if (!row || row.expiresAt <= Date.now()) return null;
  return row;
}

/** Test-only reset. */
export function clearAgentAutomationTurnsForTests(): void {
  byAgentId.clear();
}
