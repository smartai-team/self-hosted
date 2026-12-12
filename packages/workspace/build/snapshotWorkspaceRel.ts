/**
 * Snapshot-relative root for an agent's workspace files (SOUL, artifacts, etc.).
 * OpenClaw uses `~/.openclaw/workspace` for `main` → snapshot `workspace/`; other agents use `workspace/agents/<id>/`.
 * Keep aligned with workspaceRelFromCfg in server/routes/context/openClawContext.ts.
 */
export function snapshotWorkspaceRelForAgent(agentId: string): string {
  const id = String(agentId || "").trim();
  if (id === "main") return "workspace";
  return `workspace/agents/${id}`;
}
