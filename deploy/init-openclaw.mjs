// Upgrade only a pristine SAT template. Never widen a customized policy.
import { readFileSync, renameSync, writeFileSync } from "node:fs";
import { isDeepStrictEqual } from "node:util";
import { randomUUID } from "node:crypto";
import { pathToFileURL } from "node:url";

export function initialize(path, template) {
  const next = JSON.parse(readFileSync(template, "utf8"));
  let previous;
  try {
    previous = readFileSync(path, "utf8");
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  if (previous !== undefined) {
    let current;
    try {
      current = JSON.parse(previous);
    } catch {
      return "custom";
    }
    if (isDeepStrictEqual(current, next)) return "current";
    const old = structuredClone(next);
    old.tools.allow = ["read"];
    const projectStock=structuredClone(next);
    projectStock.tools.allow=projectStock.tools.allow.filter(name=>!["sat_read_lines", "sat_search_project", "sat_apply_patch", "sat_verify_project", "sat_prepare_preview"].includes(name));
    const previousStock=structuredClone(projectStock);
    previousStock.tools.allow=previousStock.tools.allow.filter(name=>!["sat_project_files","sat_read_project","sat_save_file","sat_run_code","sat_install_module"].includes(name));
    if (!isDeepStrictEqual(current, old)&&!isDeepStrictEqual(current,projectStock)&&!isDeepStrictEqual(current,previousStock)) return "custom";
  }
  const temporary = path + "." + randomUUID();
  writeFileSync(temporary, JSON.stringify(next, null, 2) + "\n", {
    flag: "wx",
    mode: 0o600,
  });
  renameSync(temporary, path);
  return previous === undefined ? "new" : "upgraded";
}
if (
  process.argv[1] &&
  import.meta.url === pathToFileURL(process.argv[1]).href
) {
  const result = initialize(
    process.env.OPENCLAW_CONFIG_PATH,
    "/etc/sat/openclaw.json",
  );
  if (result === "custom")
    console.warn(
      "Custom configuration preserved. Review the SAT client tool allowlist.",
    );
}
