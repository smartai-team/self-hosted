/**
 * OpenClaw explicit multi-agent ownership requires canonical session keys:
 * `agent:<agentId>:<rest>`. The `x-openclaw-agent-id` header is not enough for
 * non-stream `/v1/responses` when multiple agents exist — missing owner becomes
 * AgentSelectionRequiredError, which OpenClaw returns as 500 `internal error`.
 */
export function agentOwnedOpenClawSessionKey(agentIdInput: string, sessionKeyInput: string): string {
  const agentId = String(agentIdInput || "").trim();
  const sessionKey = String(sessionKeyInput || "").trim();
  if (!agentId) throw new Error("agentId is required for an OpenClaw session.");
  if (!sessionKey) throw new Error("sessionKey is required for an OpenClaw session.");
  const explicit = /^agent:([^:]+):(.+)$/.exec(sessionKey);
  if (explicit) {
    if (explicit[1] !== agentId) {
      throw new Error(`OpenClaw session owner ${explicit[1]} does not match requested agent ${agentId}.`);
    }
    return sessionKey;
  }
  return `agent:${agentId}:${sessionKey}`;
}
