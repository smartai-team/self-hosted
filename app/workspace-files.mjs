import { constants } from "node:fs";
import { lstat, open, readdir, realpath } from "node:fs/promises";
import { join, relative, isAbsolute, extname } from "node:path";

const extensions = new Set([
  ".md",
  ".txt",
  ".csv",
  ".json",
  ".yaml",
  ".yml",
  ".html",
  ".css",
  ".js",
  ".ts",
  ".py",
  ".xml",
  ".toml",
]);
function parts(path) {
  if (path === "" || path === ".") return [];
  const entries = path.split("/");
  if (
    entries.length > 12 ||
    entries.some((s) => !s || s.startsWith(".") || /[\\:\x00-\x1f]/.test(s))
  )
    throw Error("INVALID_WORKSPACE_PATH");
  return entries;
}
function allowed(name) {
  if (/^memory\.md$/i.test(name.split("/").at(-1))) return false;
  return extensions.has(extname(name).toLowerCase());
}

// On Linux traverse relative to opened directory handles. A directory rename
// cannot redirect an in-progress lookup to a sibling volume.
async function withEntry(root, path, directory, use) {
  const segments = parts(path);
  const handles = [];
  try {
    let current = await realpath(root);
    const base = current;
    const directoryFlags =
      constants.O_RDONLY | constants.O_DIRECTORY | constants.O_NOFOLLOW;
    let handle = await open(current, directoryFlags);
    handles.push(handle);
    for (const [index, part] of segments.entries()) {
      current = join(current, part);
      const candidate =
        process.platform === "linux"
          ? join("/proc/self/fd", String(handle.fd), part)
          : current;
      const flags =
        directory || index < segments.length - 1
          ? directoryFlags
          : constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW;
      handle = await open(candidate, flags);
      handles.push(handle);
    }
    if (process.platform !== "linux") {
      const resolved = await realpath(current),
        within = relative(base, resolved);
      const visible = await lstat(resolved),
        opened = await handle.stat();
      if (
        within.startsWith("..") ||
        isAbsolute(within) ||
        visible.ino !== opened.ino ||
        visible.dev !== opened.dev
      )
        throw Error("INVALID_WORKSPACE_PATH");
    }
    return await use(
      handle,
      process.platform === "linux" ? "/proc/self/fd/" + handle.fd : current,
    );
  } finally {
    await Promise.all(handles.map((h) => h.close()));
  }
}
export function workspaceFiles(root) {
  async function list(path, offset = 0) {
    const entries = await withEntry(
      root,
      path,
      true,
      async (_h, dir) => await readdir(dir, { withFileTypes: true }),
    );
    const visible = entries
      .filter(
        (e) =>
          !e.name.startsWith(".") &&
          (e.isDirectory() || (e.isFile() && allowed(e.name))),
      )
      .sort((a, b) => a.name.localeCompare(b.name));
    return {
      entries: visible.slice(offset, offset + 100).map((e) => ({
        name: e.name,
        kind: e.isDirectory() ? "directory" : "file",
      })),
      nextOffset: offset + 100 < visible.length ? offset + 100 : null,
    };
  }
  async function text(path, requireUtf8 = false, ownerImport = false) {
    if (!ownerImport && !allowed(path)) throw Error("UNSUPPORTED_FILE_TYPE");
    return withEntry(root, path, false, async (h) => {
      const stat = await h.stat();
      if (!stat.isFile() || stat.nlink !== 1)
        throw Error("INVALID_WORKSPACE_FILE");
      if (stat.size > 1024 * 1024) throw Error("FILE_TOO_LARGE");
      const bytes = await h.readFile();
      // Package hashes must cover the exact bytes, including any UTF-8 BOM.
      let content;
      try {
        content = requireUtf8
          ? new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(
              bytes,
            )
          : bytes.toString("utf8");
      } catch {
        throw Error("EXPECTED_UTF_EIGHT");
      }
      if (content.includes("\0")) throw Error("EXPECTED_TEXT");
      return content;
    });
  }
  async function read(path, offset = 0) {
    const content = await text(path);
    return {
      text: content.slice(offset, offset + 8192),
      nextOffset: offset + 8192 < content.length ? offset + 8192 : null,
    };
  }
  async function search(path, query, offset) {
    const content = await text(path);
    const matches = [];
    let at = offset;
    while (matches.length < 20) {
      at = content.indexOf(query, at);
      if (at === -1) return { matches, nextOffset: null };
      matches.push({
        offset: at,
        excerpt: content.slice(Math.max(0, at - 60), at + query.length + 80),
      });
      at += query.length;
    }
    return { matches, nextOffset: at };
  }
  async function guidance() {
    let entries;
    try {
      entries = await withEntry(
        root,
        "",
        true,
        async (_h, dir) => await readdir(dir, { withFileTypes: true }),
      );
    } catch (err) {
      if (err.code === "ENOENT") return "";
      throw err;
    }
    const files = entries
      .filter((e) => e.isFile() && /^(soul|agents?)\.md$/i.test(e.name))
      .sort((a, b) => a.name.localeCompare(b.name));
    const texts = [];
    for (const file of files.slice(0, 3)) {
      const { text } = await read(file.name);
      texts.push(file.name + "\n" + text);
    }
    return texts.join("\n\n");
  }
  return {
    list,
    read,
    search,
    guidance,
    previewMemory: () => text("MEMORY.md", true, true),
    readUtf8: (path) => text(path, true),
  };
}
