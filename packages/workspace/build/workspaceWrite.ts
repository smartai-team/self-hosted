import { isReservedHiddenFsBasename } from "./reservedFsNames.js";
import { snapshotWorkspaceRelForAgent } from "./snapshotWorkspaceRel.js";

const EDITABLE_TEXT_EXT_RE =
  /\.(md|txt|text|json|jsonl|ndjson|ya?ml|toml|ini|cfg|conf|env|log|csv|tsv|xml|html?|css|scss|less|js|mjs|cjs|ts|tsx|jsx|sh|bash|zsh|py|rb|go|rs|java|kt|swift|php|c|cc|cpp|h|hpp|sql|graphql|gql)$/i;

export function isEditableTextPath(rel: string): boolean {
  const normalized = String(rel || "").trim();
  const name = normalized.split("/").pop()?.toLowerCase() || "";
  if (!name) return false;
  return EDITABLE_TEXT_EXT_RE.test(normalized);
}

export const BUILD_WORKSPACE_ROOT = "build";
export const LEGACY_BUILD_WORKSPACE_ROOT = "sites";

export function isBuildWorkspacePath(rel: string): boolean {
  return (
    rel === BUILD_WORKSPACE_ROOT ||
    rel.startsWith(`${BUILD_WORKSPACE_ROOT}/`) ||
    rel === LEGACY_BUILD_WORKSPACE_ROOT ||
    rel.startsWith(`${LEGACY_BUILD_WORKSPACE_ROOT}/`)
  );
}

export function buildWorkspacePathError(tool: string): string {
  return `${tool} path must be build/ or under build/ (legacy sites/ is still accepted)`;
}

/** Same path rules as `ai-multi-apply` / Build snapshot writes under `build/`. */
export function buildSitesWorkspaceUpserts(
  agentId: string,
  edits: Array<{ path: string; content: string }>,
  safeRelPathFn: (p: string) => string,
): { upserts: Record<string, string>; sitesPaths: string[] } {
  const agentBase = snapshotWorkspaceRelForAgent(agentId);
  const upserts: Record<string, string> = {};
  const sitesPaths: string[] = [];
  let total = 0;
  for (const e of edits) {
    let rel: string;
    try {
      rel = safeRelPathFn(e.path);
    } catch {
      throw new Error("Invalid path");
    }
    if (!isBuildWorkspacePath(rel) || rel === BUILD_WORKSPACE_ROOT || rel === LEGACY_BUILD_WORKSPACE_ROOT) {
      throw new Error("Paths must stay under build/ (legacy sites/ is still accepted)");
    }
    const c = String(e.content ?? "");
    if (c.length > 200_000) throw new Error("Single file content too large");
    total += c.length;
    if (total > 1_200_000) throw new Error("Combined edits too large");
    const fullRel = `${agentBase}/${rel}`.replace(/\/+/g, "/");
    upserts[fullRel] = c;
    sitesPaths.push(rel);
  }
  return { upserts, sitesPaths };
}

export async function runBuildCopilotWorkspaceWrite(args: {
  workspaceAgentId: string;
  files: Array<{ path: string; content: string }>;
  safeRelPath: (p: string) => string;
  writeSnapshot: (
    upserts: Record<string, string>,
    transformText?: Record<string, (text: string) => string>,
    audit?: { reason?: string; note?: string | null },
    lockOpts?: { waitMs?: number },
    extra?: {
      skipPrefixes?: string[];
      renamePrefixes?: Array<{ from: string; to: string }>;
      upsertBytes?: Record<string, Buffer>;
    },
  ) => Promise<void>;
  maybeRestartOpenclaw?: (opts: { reason: string }) => Promise<unknown>;
}): Promise<{ ok: true; sitesPaths: string[] } | { ok: false; error: string }> {
  for (const f of args.files) {
    let rel: string;
    try {
      rel = args.safeRelPath(String(f.path || "").trim());
    } catch {
      return { ok: false, error: `Invalid path: ${f.path}` };
    }
    if (!isBuildWorkspacePath(rel) || rel === BUILD_WORKSPACE_ROOT || rel === LEGACY_BUILD_WORKSPACE_ROOT) {
      return { ok: false, error: `${buildWorkspacePathError("workspace_write")}: ${rel}` };
    }
    if (!isEditableTextPath(rel)) {
      return { ok: false, error: `Refusing to write non-text path: ${rel}` };
    }
    const leaf = rel.split("/").pop() || "";
    if (isReservedHiddenFsBasename(leaf)) {
      return { ok: false, error: `Path not writable: ${rel}` };
    }
  }

  let upserts: Record<string, string>;
  let sitesPaths: string[];
  try {
    const built = buildSitesWorkspaceUpserts(args.workspaceAgentId, args.files, args.safeRelPath);
    upserts = built.upserts;
    sitesPaths = built.sitesPaths;
  } catch (e) {
    return { ok: false, error: String((e as Error)?.message || e) };
  }

  try {
    await args.writeSnapshot(upserts, undefined, { reason: "build_copilot_workspace_write" });
    await args.maybeRestartOpenclaw?.({ reason: `build_copilot_write:${args.workspaceAgentId}` }).catch(() => null);
    return { ok: true, sitesPaths };
  } catch (e) {
    return { ok: false, error: String((e as Error)?.message || e) };
  }
}
