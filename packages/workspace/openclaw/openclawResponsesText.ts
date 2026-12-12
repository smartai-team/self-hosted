export function extractOpenResponsesTextFromUnknown(resp: any): string {
  try {
    const out: string[] = [];
    const output = Array.isArray(resp?.output) ? resp.output : [];
    for (const item of output) {
      const content = Array.isArray(item?.content) ? item.content : [];
      for (const part of content) {
        if (part?.type === "output_text" && typeof part?.text === "string") out.push(part.text);
      }
    }
    const joined = out.join("\n").trim();
    if (joined) return joined;
  } catch {
    /* ignore */
  }
  if (typeof resp?.text === "string") return resp.text;
  if (typeof resp?.output_text === "string") return resp.output_text;
  return JSON.stringify(resp, null, 2);
}
