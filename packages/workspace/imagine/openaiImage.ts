export type ImagineGeneratedAsset = {
  bytes: Buffer;
  mimeType: string;
  extension: string;
};

export type ImageTransport = {
  fetch: (url: string, init: RequestInit) => Promise<Response>;
  json: (response: Response) => Promise<unknown>;
  download: (url: string) => Promise<ImagineGeneratedAsset>;
};

export function openaiImageSizeForAspect(aspect: string): string {
  if (aspect === "9:16" || aspect === "3:4") return "1024x1536";
  if (aspect === "16:9" || aspect === "4:3" || aspect === "21:9") return "1536x1024";
  return "1024x1024";
}

export function extractInlineImagePart(payload: unknown): ImagineGeneratedAsset | null {
  const walk = (node: unknown): ImagineGeneratedAsset | null => {
    if (!node) return null;
    if (Array.isArray(node)) {
      for (const item of node) {
        const found = walk(item);
        if (found) return found;
      }
      return null;
    }
    if (typeof node !== "object") return null;
    const o = node as Record<string, unknown>;
    const inline = (o.inlineData || o.inline_data) as Record<string, unknown> | undefined;
    const b64 = String(inline?.data || o.b64_json || o.b64Json || "").trim();
    const mime = String(inline?.mimeType || inline?.mime_type || o.mimeType || "image/png").trim() || "image/png";
    if (b64 && /^[A-Za-z0-9+/=\s]+$/.test(b64.slice(0, 80))) {
      try {
        const bytes = Buffer.from(b64.replace(/\s+/g, ""), "base64");
        if (bytes.length > 32) {
          return {
            bytes,
            mimeType: mime,
            extension: mime.includes("jpeg") || mime.includes("jpg") ? "jpg" : mime.includes("webp") ? "webp" : "png",
          };
        }
      } catch {
        /* ignore */
      }
    }
    for (const value of Object.values(o)) {
      const found = walk(value);
      if (found) return found;
    }
    return null;
  };
  return walk(payload);
}

export function extractRemoteMediaUrl(payload: unknown): string | null {
  const urls: string[] = [];
  const visit = (node: unknown, depth: number) => {
    if (!node || depth > 8) return;
    if (typeof node === "string") {
      const url = node.trim();
      if (/^https?:\/\//i.test(url) && !/status|cancel/i.test(url)) urls.push(url);
      return;
    }
    if (Array.isArray(node)) {
      for (const item of node) visit(item, depth + 1);
      return;
    }
    if (typeof node !== "object") return;
    const o = node as Record<string, unknown>;
    for (const key of ["url", "image_url", "video_url", "uri", "href", "public_url"]) {
      const v = o[key];
      if (typeof v === "string" && /^https?:\/\//i.test(v.trim())) urls.push(v.trim());
    }
    for (const value of Object.values(o)) visit(value, depth + 1);
  };
  visit(payload, 0);
  const preferred = urls.find((url) => /\.(png|jpe?g|webp|gif|mp4|webm)(\?|$)/i.test(url));
  return preferred || urls[0] || null;
}

export async function generateOpenAiImage(args: {
  cred: { value: string };
  prompt: string;
  aspectRatio: string;
  reference?: { bytes: Uint8Array; mimeType: string } | null;
}, io: ImageTransport): Promise<ImagineGeneratedAsset> {
  const size = openaiImageSizeForAspect(args.aspectRatio);
  if (args.reference?.bytes.length) {
    const form = new FormData();
    form.set("model", "gpt-image-2");
    form.set("prompt", args.prompt);
    form.set("size", size);
    form.set("n", "1");
    const ext = args.reference.mimeType.includes("png")
      ? "png"
      : args.reference.mimeType.includes("webp")
        ? "webp"
        : "jpg";
    form.set("image", new Blob([new Uint8Array(args.reference.bytes)], { type: args.reference.mimeType }), `reference.${ext}`);
    const res = await io.fetch("https://api.openai.com/v1/images/edits", {
      method: "POST",
      headers: { Authorization: `Bearer ${args.cred.value}` },
      body: form,
    });
    const json = (await io.json(res).catch(() => null)) as unknown;
    if (!res.ok) {
      const err =
        json && typeof json === "object"
          ? String((json as Record<string, any>)?.error?.message || (json as Record<string, any>)?.error || "")
          : "";
      throw new Error(err || `OpenAI image edit failed (${res.status}).`);
    }
    const inline = extractInlineImagePart(json);
    if (inline) return inline;
    const url = extractRemoteMediaUrl(json);
    if (url) return io.download(url);
    throw new Error("OpenAI did not return an edited image.");
  }
  const res = await io.fetch("https://api.openai.com/v1/images/generations", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${args.cred.value}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      model: "gpt-image-2",
      prompt: args.prompt,
      size,
      n: 1,
    }),
  });
  const json = (await io.json(res).catch(() => null)) as unknown;
  if (!res.ok) {
    const err =
      json && typeof json === "object"
        ? String((json as Record<string, any>)?.error?.message || (json as Record<string, any>)?.error || "")
        : "";
    throw new Error(err || `OpenAI image generation failed (${res.status}).`);
  }
  const inline = extractInlineImagePart(json);
  if (inline) return inline;
  const url = extractRemoteMediaUrl(json);
  if (url) return io.download(url);
  throw new Error("OpenAI did not return an image.");
}
