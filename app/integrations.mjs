import { readFile } from "node:fs/promises";
import { createHash, timingSafeEqual } from "node:crypto";

// Connector destinations and credentials come only from the operator-mounted file.
export async function readConnector(configPath, name, signal, send = fetch) {
  if (!configPath) throw Error("CONNECTOR_NOT_CONFIGURED");
  const config = JSON.parse(await readFile(configPath, "utf8"));
  if (!Object.hasOwn(config, name)) throw Error("CONNECTOR_NOT_CONFIGURED");
  const { url, bearer } = config[name];
  return readEndpoint(url,bearer,signal,send);
}
export async function readEndpoint(url,bearer,signal,send=fetch){
  const target = new URL(url);
  if (target.protocol !== "https:" || target.username || target.password)
    throw Error("CONNECTOR_CONFIG_INVALID");
  const response = await send(target, {
    method: "GET",
    redirect: "error",
    headers: bearer ? { Authorization: "Bearer " + bearer } : {},
    signal: AbortSignal.any([signal, AbortSignal.timeout(15000)]),
  });
  if (!response.ok || !response.body) throw Error("CONNECTOR_REQUEST_FAILED");
  const reader = response.body.getReader();
  const chunks = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 24000) throw Error("CONNECTOR_RESULT_TOO_LARGE");
      chunks.push(value);
    }
  } finally {
    await reader.cancel();
  }
  return Buffer.concat(chunks).toString("utf8");
}

export function acceptsSmsRelay(header, env) {
  const key = env.SAT_SMS_RELAY_TOKEN;
  if (!key || key.length < 32 || !env.SAT_SMS_OWNER_NUMBER) return false;
  const hash = (value) => createHash("sha256").update(value).digest();
  return timingSafeEqual(hash(header || ""), hash("Bearer " + key));
}

// Return only operator-defined aliases. Never pass endpoint URLs or secrets into the UI.
export async function connectorNames(configPath) {
  if (!configPath) return [];
  const config=JSON.parse(await readFile(configPath,"utf8"));
  if(!config || typeof config!=="object" || Array.isArray(config)) throw Error("CONNECTOR_CONFIG_INVALID");
  return Object.keys(config).filter(name=>{
    if(!/^[a-z0-9][a-z0-9_-]{0,63}$/.test(name)) return false;
    try {
      const url=new URL(config[name].url);
      return url.protocol==="https:" && !url.username && !url.password;
    } catch {return false}
  }).sort();
}
