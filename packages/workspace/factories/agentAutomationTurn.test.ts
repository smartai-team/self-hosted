import assert from "node:assert/strict";
import { beforeEach, describe, it } from "node:test";
import {
  automationKindFromSource,
  beginAgentAutomationTurn,
  clearAgentAutomationTurnsForTests,
  getAgentAutomationTurn,
} from "./agentAutomationTurn.js";

describe("agentAutomationTurn", () => {
  beforeEach(() => clearAgentAutomationTurnsForTests());

  it("marks a turn for the duration and clears on dispose", () => {
    const end = beginAgentAutomationTurn({ agentId: "ea", kind: "pulse", label: "Morning pulse" });
    const turn = getAgentAutomationTurn("@EA");
    assert.equal(turn?.kind, "pulse");
    assert.equal(turn?.label, "Morning pulse");
    end();
    assert.equal(getAgentAutomationTurn("ea"), null);
  });

  it("keeps agents separate so one automation does not speak for another", () => {
    const endEa = beginAgentAutomationTurn({ agentId: "ea", kind: "cron", label: "Digest" });
    assert.equal(getAgentAutomationTurn("main"), null);
    endEa();
  });

  it("restores the outer turn when a nested one ends", () => {
    const endOuter = beginAgentAutomationTurn({ agentId: "ea", kind: "pulse", label: "Outer" });
    const endInner = beginAgentAutomationTurn({ agentId: "ea", kind: "pulse", label: "Inner" });
    assert.equal(getAgentAutomationTurn("ea")?.label, "Inner");
    endInner();
    // Pulse dispatch nests; the outer turn is still running.
    assert.equal(getAgentAutomationTurn("ea")?.label, "Outer");
    endOuter();
    assert.equal(getAgentAutomationTurn("ea"), null);
  });

  it("does not let a finished turn clear the one that replaced it", () => {
    const endFirst = beginAgentAutomationTurn({ agentId: "ea", kind: "pulse", label: "First" });
    const endSecond = beginAgentAutomationTurn({ agentId: "ea", kind: "cron", label: "Second" });
    endFirst();
    assert.equal(getAgentAutomationTurn("ea")?.label, "Second");
    endSecond();
  });

  it("reads the kind off cron and pulse dispatch tags", () => {
    assert.equal(automationKindFromSource("pulse.scheduled"), "pulse");
    assert.equal(automationKindFromSource("cron.standard"), "cron");
    assert.equal(automationKindFromSource("chat.send"), null);
    assert.equal(automationKindFromSource(""), null);
  });
});
