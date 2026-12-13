// The caller owns path validation, access, revision checks and persistence.
// Coordinates are one-based. Keep original line endings for exact edits.
export function readLines(text: string, startLine: number, endLine: number) {
  const lines = text.split("\n");
  if (!Number.isSafeInteger(startLine) || !Number.isSafeInteger(endLine) ||
      startLine < 1 || endLine < startLine || startLine > lines.length)
    throw Error("INVALID_LINE_RANGE");
  const last = Math.min(endLine, lines.length, startLine + 199);
  let end = startLine, excerpt = lines[startLine - 1];
  while (end < last && excerpt.length + 1 + lines[end].length <= 8000)
    excerpt += "\n" + lines[end++];
  const truncated = excerpt.length > 8000;
  return {
    text: excerpt.slice(0, 8000), startLine, endLine: end,
    totalLines: lines.length, nextLine: end < lines.length ? end + 1 : null, truncated,
  };
}

export function searchLines(text: string, query: string, startLine = 1, limit = 20) {
  if (!query || /[\r\n]/.test(query) || query.length > 200 ||
      !Number.isSafeInteger(startLine) || startLine < 1 ||
      !Number.isSafeInteger(limit) || limit < 1 || limit > 20)
    throw Error("INVALID_SEARCH");
  const matches = [];
  const lines = text.split("\n");
  for (let index = startLine - 1; index < lines.length; index++) {
    const at = lines[index].indexOf(query);
    if (at < 0) continue;
    if (matches.length === limit) return { matches, nextLine: index + 1 };
    matches.push({
      line: index + 1, column: at + 1,
      excerpt: lines[index].slice(Math.max(0, at - 60), at + query.length + 80),
    });
  }
  return { matches, nextLine: null };
}

export function applyExactEdits(text: string, edits: readonly { before: string; after: string }[]) {
  if (!edits.length || edits.length > 16) throw Error("INVALID_EDIT_COUNT");
  // Resolve every span against the original, even if another edit introduces
  // the same string. Detect overlapping occurrences such as "aa" in "aaa".
  const spans = edits.map(({ before, after }) => {
    if (!before || before === after) throw Error("EMPTY_EDIT");
    const at = text.indexOf(before);
    if (at < 0) throw Error("EDIT_NOT_FOUND");
    if (text.indexOf(before, at + 1) >= 0) throw Error("EDIT_AMBIGUOUS");
    return { at, end: at + before.length, after };
  }).sort((a,b) => a.at - b.at);
  let cursor = 0, result = "";
  for (const { at, end, after } of spans) {
    if (at < cursor) throw Error("OVERLAPPING_EDITS");
    result += text.slice(cursor, at) + after;
    cursor = end;
  }
  return result + text.slice(cursor);
}
