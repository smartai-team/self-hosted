/**
 * Typed sockets for Imagine graph. Built-in nodes plus user-saved custom bundles.
 * Connections match by socket kind, not hardcoded source→shot pairs.
 */

export type ImagineSocketKind = "image" | "prompt" | "model" | "camera" | "look";

export type ImagineCustomOperator = "bundle" | "mix-look" | "mix-prompt" | "mix-camera";

export type ImagineCustomNodeDef = {
  id: string;
  label: string;
  operator: ImagineCustomOperator;
  lookId?: string;
  cameraId?: string;
  prompt?: string;
  createdAt: string;
};

export type ImagineGraphNodeLike = {
  type?: string | null;
  data?: Record<string, unknown>;
};

const IMAGE_OUT = new Set(["image", "lastFrame"]);
const IMAGE_IN = new Set(["reference", "source", "start", "end"]);

export function imagineOutputKind(args: {
  sourceType?: string | null;
  sourceHandle?: string | null;
}): ImagineSocketKind | null {
  const type = String(args.sourceType || "");
  const handle = String(args.sourceHandle || "");
  if (IMAGE_OUT.has(handle) && (type === "cast" || type === "shot")) return "image";
  if (handle === "prompt" && (type === "prompt" || type === "mix" || type === "custom")) return "prompt";
  if (handle === "model" && type === "model") return "model";
  if (handle === "camera" && (type === "camera" || type === "mix" || type === "custom")) return "camera";
  if (handle === "look" && (type === "moodboard" || type === "mix" || type === "custom")) return "look";
  return null;
}

export function imagineInputKind(args: {
  targetType?: string | null;
  targetHandle?: string | null;
}): ImagineSocketKind | null {
  const type = String(args.targetType || "");
  const handle = String(args.targetHandle || "");
  if (type === "shot") {
    if (handle === "prompt") return "prompt";
    if (handle === "model") return "model";
    if (handle === "camera" || handle === "cameraMix") return "camera";
    if (handle === "look") return "look";
    if (IMAGE_IN.has(handle)) return "image";
    return null;
  }
  if (type === "mix" || type === "custom") {
    if (handle === "a" || handle === "b" || handle === "prompt" || handle === "look" || handle === "camera") {
      return mixKindFromHandle(handle, args.targetType, undefined);
    }
  }
  return null;
}

function mixKindFromHandle(
  handle: string,
  type?: string | null,
  mixKind?: string | null,
): ImagineSocketKind | null {
  if (handle === "prompt") return "prompt";
  if (handle === "look") return "look";
  if (handle === "camera") return "camera";
  const kind = String(mixKind || "").trim();
  if (kind === "prompt" || kind === "look" || kind === "camera") return kind;
  if (type === "mix") return "look";
  return "look";
}

export function imagineMixKind(node: ImagineGraphNodeLike | null | undefined): ImagineSocketKind {
  const raw = String(node?.data?.mixKind || node?.data?.operator || "").trim();
  if (raw === "prompt" || raw === "mix-prompt") return "prompt";
  if (raw === "camera" || raw === "mix-camera") return "camera";
  return "look";
}

export function imagineMixSocketLabel(args: {
  slot: "A" | "B";
  sourceType?: string | null;
  sourceHandle?: string | null;
}): string {
  const type = String(args.sourceType || "").trim();
  if (!type) return args.slot;
  if (type === "mix") return `Mix ${args.slot}`;
  if (type === "camera") return `Camera ${args.slot}`;
  if (type === "moodboard") return `Look ${args.slot}`;
  if (type === "prompt") return `Prompt ${args.slot}`;
  const kind = imagineOutputKind({ sourceType: type, sourceHandle: args.sourceHandle });
  if (kind === "camera") return `Camera ${args.slot}`;
  if (kind === "look") return `Look ${args.slot}`;
  if (kind === "prompt") return `Prompt ${args.slot}`;
  return args.slot;
}

export function isValidImagineSocketConnection(args: {
  sourceType?: string | null;
  targetType?: string | null;
  sourceHandle?: string | null;
  targetHandle?: string | null;
  targetMixKind?: string | null;
}): boolean {
  const out = imagineOutputKind({ sourceType: args.sourceType, sourceHandle: args.sourceHandle });
  if (!out) return false;
  const targetType = String(args.targetType || "");
  const handle = String(args.targetHandle || "");
  if (targetType === "mix" || targetType === "custom") {
    const kind =
      handle === "a" || handle === "b"
        ? imagineMixKind({ type: targetType, data: { mixKind: args.targetMixKind || "" } })
        : imagineInputKind({ targetType, targetHandle: handle });
    return kind === out;
  }
  const inn = imagineInputKind({ targetType: args.targetType, targetHandle: args.targetHandle });
  return inn === out;
}

export function sanitizeImagineCustomNodeDef(raw: unknown): ImagineCustomNodeDef | null {
  if (!raw || typeof raw !== "object") return null;
  const row = raw as Record<string, unknown>;
  const id = String(row.id || "").trim().slice(0, 80);
  const label = String(row.label || "").replace(/\s+/g, " ").trim().slice(0, 48);
  const operator = String(row.operator || "bundle") as ImagineCustomOperator;
  if (!id || !label) return null;
  if (!["bundle", "mix-look", "mix-prompt", "mix-camera"].includes(operator)) return null;
  return {
    id,
    label,
    operator,
    lookId: String(row.lookId || "").trim().slice(0, 80) || undefined,
    cameraId: String(row.cameraId || "").trim().slice(0, 40) || undefined,
    prompt: String(row.prompt || "").trim().slice(0, 4000) || undefined,
    createdAt: String(row.createdAt || "").trim() || new Date().toISOString(),
  };
}

export function bundleFromSelection(args: {
  label: string;
  nodes: Array<{ type?: string | null; data?: Record<string, unknown> }>;
}): Omit<ImagineCustomNodeDef, "id" | "createdAt"> {
  const promptParts: string[] = [];
  let lookId = "";
  let cameraId = "";
  for (const node of args.nodes) {
    const type = String(node.type || "");
    const data = node.data || {};
    if (type === "prompt" || type === "shot") {
      const text = String(data.prompt || "").trim();
      if (text) promptParts.push(text);
    }
    if ((type === "moodboard" || type === "custom") && !lookId) lookId = String(data.lookId || "").trim();
    if ((type === "camera" || type === "custom") && !cameraId) cameraId = String(data.cameraId || "").trim();
  }
  return {
    label: args.label.replace(/\s+/g, " ").trim().slice(0, 48) || "Custom node",
    operator: "bundle",
    lookId: lookId || undefined,
    cameraId: cameraId || undefined,
    prompt: promptParts.join(". ").slice(0, 4000) || undefined,
  };
}

export default {
  bundleFromSelection,
  imagineInputKind,
  imagineMixKind,
  imagineMixSocketLabel,
  imagineOutputKind,
  isValidImagineSocketConnection,
  sanitizeImagineCustomNodeDef,
};
