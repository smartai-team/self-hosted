/**
 * Smart AI Team app state under workspace/ (no Node imports — safe for Vite client).
 * Snapshot reads use `workspaceTeamDataPath.ts` (readText wrapper).
 */
export const WORKSPACE_TEAM_DATA_PREFIX = "workspace/.smart-ai-team";

/** Directory basename under `workspace/` (sat.js, tasks.json, broker helpers). */
export const WORKSPACE_TEAM_DATA_DIR_BASENAME = ".smart-ai-team";

/** Composer attachments; the only team-data subtree exposed through the user-facing FS browser. */
export const CHAT_UPLOADS_REL_SUFFIX = "chat-uploads";

export function isWorkspaceTeamDataDirBasename(name: string): boolean {
  return String(name || "") === WORKSPACE_TEAM_DATA_DIR_BASENAME;
}

function normalizeTeamDataRel(rel: string): string {
  return String(rel || "")
    .trim()
    .replace(/^\/+/, "")
    .replace(/\/+$/, "");
}

/** True for `workspace/.smart-ai-team/...` or browse-form `.smart-ai-team/...`. */
export function isWorkspaceTeamDataRel(rel: string): boolean {
  const p = normalizeTeamDataRel(rel);
  if (!p) return false;
  if (p === WORKSPACE_TEAM_DATA_DIR_BASENAME || p.startsWith(`${WORKSPACE_TEAM_DATA_DIR_BASENAME}/`)) return true;
  if (p === WORKSPACE_TEAM_DATA_PREFIX || p.startsWith(`${WORKSPACE_TEAM_DATA_PREFIX}/`)) return true;
  return false;
}

/** True for chat composer attachment paths (snapshot or browse form). */
export function isChatUploadBrowsePath(rel: string): boolean {
  const p = normalizeTeamDataRel(rel);
  if (!p) return false;
  const prefixes = [
    `${WORKSPACE_TEAM_DATA_PREFIX}/${CHAT_UPLOADS_REL_SUFFIX}`,
    `${WORKSPACE_TEAM_DATA_DIR_BASENAME}/${CHAT_UPLOADS_REL_SUFFIX}`,
  ];
  return prefixes.some((prefix) => p === prefix || p.startsWith(`${prefix}/`));
}

/**
 * Hide platform team-data (BOOTSTRAP, sat.js, secrets.sh, tasks, …) from the Files UI.
 * Chat attachment paths under chat-uploads/ remain readable/writable via FS.
 */
export function isUserFacingWorkspaceTeamDataBlocked(rel: string): boolean {
  if (!isWorkspaceTeamDataRel(rel)) return false;
  if (isChatUploadBrowsePath(rel)) return false;
  return true;
}
