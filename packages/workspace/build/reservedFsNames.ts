/**
 * Basenames hidden from the file browser and blocked from user-facing read/preview/download.
 * Includes AGENTS.md (any casing): platform-managed body; org chart still edits via /api/team/agents-md.
 * Server enforces; client mirrors for early validation and URL cleanup.
 */
import { isUserFacingWorkspaceTeamDataBlocked } from "./workspaceTeamDataPrefix.js";

const RESERVED_HIDDEN_FS_BASENAMES = new Set([
  ".sat-tenant-computer-private",
  "openclaw.json",
  "auth-profiles.json",
  "agents.md",
  "sat",
  "secrets",
  "team-data",
  "teams",
]);

/** Internal directory names whose entire subtree must stay out of user-facing FS routes. */
const RESERVED_HIDDEN_FS_DIRECTORY_BASENAMES = new Set(["secrets", "team-data", "teams", ".sat-tenant-computer-private"]);

/** Per-agent env files synced from Secret Manager; live next to `workspace/` under the live-state root. */
export const TENANT_SECRETS_DIR = "secrets";

export function isReservedHiddenFsBasename(basename: string): boolean {
  const b = String(basename || "").trim().toLowerCase();
  return RESERVED_HIDDEN_FS_BASENAMES.has(b);
}

export function isTenantSecretsPath(rel: string): boolean {
  const p = String(rel || "").trim().replace(/^\/+/, "");
  return p === TENANT_SECRETS_DIR || p.startsWith(`${TENANT_SECRETS_DIR}/`);
}

/** Block user-facing FS browser access to reserved basenames, tenant secrets, and platform team-data. */
export function isUserFacingFsPathBlocked(rel: string): boolean {
  const p = String(rel || "").trim().replace(/^\/+/, "");
  if (!p) return false;
  if (isTenantSecretsPath(p)) return true;
  if (isUserFacingWorkspaceTeamDataBlocked(p)) return true;
  const segments = p.split("/").filter(Boolean);
  if (segments.some((segment) => RESERVED_HIDDEN_FS_DIRECTORY_BASENAMES.has(segment.toLowerCase()))) {
    return true;
  }
  const leaf = segments.pop() || "";
  return isReservedHiddenFsBasename(leaf);
}
