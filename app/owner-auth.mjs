import {createHash, scrypt, timingSafeEqual} from "node:crypto";
import {promisify} from "node:util";

const derive = promisify(scrypt);
const digest = value => createHash("sha256").update(value).digest();

// Existing owner tokens keep their exact Basic credentials. The interactive
// installer stores a verifier instead. Never accept that verifier as a password.
export function ownerAuth(setting) {
  if (!setting || setting.length < 32) {
    throw Error("Set SAT_OWNER_TOKEN to a random secret of at least 32 characters");
  }
  if (!setting.startsWith("sat-scrypt-v1.")) {
    const expected = digest("Basic " + Buffer.from("owner:" + setting).toString("base64"));
    return header => timingSafeEqual(expected, digest(header || ""));
  }
  const match = /^sat-scrypt-v1\.([0-9a-f]{32})\.([0-9a-f]{64})$/.exec(setting);
  if (!match) throw Error("Invalid owner password verifier");
  const salt = Buffer.from(match[1], "hex");
  const expected = Buffer.from(match[2], "hex");
  let verified;
  const pending = new Map();
  let tail = Promise.resolve();
  return async header => {
    if (!header || header.length > 720 || !/^Basic [A-Za-z0-9+/]+=*$/.test(header)) return false;
    const value = Buffer.from(header.slice(6), "base64");
    if (value.length < 18 || value.length > 518 || !value.subarray(0, 6).equals(Buffer.from("owner:"))) return false;
    const fingerprint = digest(value);
    if (verified && timingSafeEqual(verified, fingerprint)) return true;
    // Coalesce parallel browser loads and bound memory used by unauthenticated attempts.
    const id = fingerprint.toString("hex");
    if (pending.has(id)) return pending.get(id);
    if (pending.size >= 4) return false;
    const result = tail.then(async () => {
      const key = await derive(value.subarray(6), salt, 32, {
        N: 32768, r: 8, p: 3, maxmem: 64 * 1024 * 1024,
      });
      if (!timingSafeEqual(key, expected)) return false;
      verified = fingerprint;
      return true;
    }).finally(() => pending.delete(id));
    pending.set(id, result);
    tail = result.catch(() => false);
    return result;
  };
}
