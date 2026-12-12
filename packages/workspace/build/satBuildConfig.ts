/**
 * Hidden `.sat-build/` metadata under a sites project: entrypoint for preview/copilot + preview-focus signaling.
 * Paths are workspace-relative (e.g. sites/my-app/...).
 */
export const SAT_BUILD_DIR = ".sat-build";
export const SAT_BUILD_CONFIG_FILE = "sat-build-config.json";
export const SAT_BUILD_PREVIEW_FOCUS_FILE = "preview-focus.json";

export function satBuildConfigRelPath(projectBaseRel: string): string {
  const b = String(projectBaseRel || "").replace(/^\/+|\/+$/g, "");
  return b ? `${b}/${SAT_BUILD_DIR}/${SAT_BUILD_CONFIG_FILE}` : `${SAT_BUILD_DIR}/${SAT_BUILD_CONFIG_FILE}`;
}

export function satBuildPreviewFocusRelPath(projectBaseRel: string): string {
  const b = String(projectBaseRel || "").replace(/^\/+|\/+$/g, "");
  return b ? `${b}/${SAT_BUILD_DIR}/${SAT_BUILD_PREVIEW_FOCUS_FILE}` : `${SAT_BUILD_DIR}/${SAT_BUILD_PREVIEW_FOCUS_FILE}`;
}

/** First build/ segment: build/foo → build/foo; build/git/repo → build/git/repo */
export function inferBuildProjectBase(workspacePath: string | null | undefined): string | null {
  const p = String(workspacePath || "")
    .trim()
    .replace(/^\/+/, "");
  if (!p.startsWith("build/")) return null;
  const rest = p.slice("build/".length);
  const parts = rest.split("/").filter(Boolean);
  if (!parts.length) return null;
  if (parts[0] === "git" && parts.length >= 2) {
    return `build/git/${parts[1]}`;
  }
  return `build/${parts[0]}`;
}

/** First sites segment: sites/foo → sites/foo; sites/git/repo → sites/git/repo */
export function inferSatBuildProjectBase(workspacePath: string | null | undefined): string | null {
  const p = String(workspacePath || "")
    .trim()
    .replace(/^\/+/, "");
  if (!p.startsWith("sites/")) return null;
  const rest = p.slice("sites/".length);
  const parts = rest.split("/").filter(Boolean);
  if (!parts.length) return null;
  if (parts[0] === "git" && parts.length >= 2) {
    return `sites/git/${parts[1]}`;
  }
  return `sites/${parts[0]}`;
}

export type SatBuildConfig = {
  entrypoint: string;
  description?: string;
};

export function parseSatBuildConfigJson(raw: string): SatBuildConfig | null {
  try {
    const j = JSON.parse(String(raw || "")) as Record<string, unknown>;
    const entrypoint = String(j.entrypoint || "").trim();
    if (!entrypoint) return null;
    const description = typeof j.description === "string" ? j.description.trim() : undefined;
    return { entrypoint, ...(description ? { description } : {}) };
  } catch {
    return null;
  }
}

/**
 * Resolve configured entrypoint to a workspace path under sites/.
 * `projectBaseRel` is e.g. sites/my-app (no trailing slash).
 */
export function resolveSatBuildEntrypointWorkspacePath(projectBaseRel: string, entrypoint: string): string {
  const ep = String(entrypoint || "").trim().replace(/^\/+|\/+$/g, "");
  const base = String(projectBaseRel || "").replace(/^\/+|\/+$/g, "");
  if (!ep) return `${base}/index.html`;
  if (ep.startsWith("sites/")) return ep;
  return base ? `${base}/${ep}` : ep;
}

export type SatBuildPreviewFocusPayload = {
  v: number;
  ts: number;
  mode: "entrypoint" | "path" | "preview_url";
  /** For mode path — workspace path under sites/ */
  workspacePath?: string;
  /** For mode preview_url — same-origin /api/fs/.../preview/... only */
  previewUrl?: string;
};

export function parseSatBuildPreviewFocusJson(raw: string): SatBuildPreviewFocusPayload | null {
  try {
    const j = JSON.parse(String(raw || "")) as Record<string, unknown>;
    const v = Number(j.v);
    const ts = Number(j.ts);
    const mode = String(j.mode || "").trim();
    if (v !== 1 || !Number.isFinite(ts)) return null;
    if (mode !== "entrypoint" && mode !== "path" && mode !== "preview_url") return null;
    const workspacePath = typeof j.workspacePath === "string" ? j.workspacePath.trim() : undefined;
    const previewUrl = typeof j.previewUrl === "string" ? j.previewUrl.trim() : undefined;
    return { v: 1, ts, mode: mode as SatBuildPreviewFocusPayload["mode"], workspacePath, previewUrl };
  } catch {
    return null;
  }
}

export function isAllowedBuildPreviewIframeUrl(url: string): boolean {
  const u = String(url || "").trim();
  if (!u.startsWith("/api/fs/")) return false;
  if (!/\/preview(\/|$)/.test(u)) return false;
  if (u.includes("..")) return false;
  return true;
}
