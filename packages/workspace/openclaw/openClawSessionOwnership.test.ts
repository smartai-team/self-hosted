import assert from "node:assert/strict";
import test from "node:test";
import { agentOwnedOpenClawSessionKey } from "./openClawSessionOwnership";

test("qualifies bare OpenClaw sessions with their explicit agent owner", () => {
  assert.equal(
    agentOwnedOpenClawSessionKey("main", "mc-lite:web-ide-sse:abc"),
    "agent:main:mc-lite:web-ide-sse:abc",
  );
  assert.equal(
    agentOwnedOpenClawSessionKey("builder", "agent:builder:mc-lite:web-ide-build:abc"),
    "agent:builder:mc-lite:web-ide-build:abc",
  );
});

test("SMS threads get an explicit agent owner", () => {
  assert.equal(
    agentOwnedOpenClawSessionKey("ios-dev", "sms:ios-dev:sms:+15618667404"),
    "agent:ios-dev:sms:ios-dev:sms:+15618667404",
  );
});

test("rejects cross-agent OpenClaw session reuse", () => {
  assert.throws(
    () => agentOwnedOpenClawSessionKey("main", "agent:builder:mc-lite:web-ide-build:abc"),
    /does not match requested agent/,
  );
});
