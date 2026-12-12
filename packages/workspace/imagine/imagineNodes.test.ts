import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { bundleFromSelection, imagineMixSocketLabel, isValidImagineSocketConnection } from "./imagineNodes";

describe("imagineNodes", () => {
  it("allows Comfy-style mix and custom sockets, not only shot targets", () => {
    assert.equal(
      isValidImagineSocketConnection({
        sourceType: "moodboard",
        targetType: "mix",
        sourceHandle: "look",
        targetHandle: "a",
        targetMixKind: "look",
      }),
      true,
    );
    assert.equal(
      isValidImagineSocketConnection({
        sourceType: "mix",
        targetType: "shot",
        sourceHandle: "look",
        targetHandle: "look",
      }),
      true,
    );
    assert.equal(
      isValidImagineSocketConnection({
        sourceType: "camera",
        targetType: "mix",
        sourceHandle: "camera",
        targetHandle: "b",
        targetMixKind: "camera",
      }),
      true,
    );
    assert.equal(
      isValidImagineSocketConnection({
        sourceType: "prompt",
        targetType: "shot",
        sourceHandle: "image",
        targetHandle: "start",
      }),
      false,
    );
  });

  it("saves a selection as a reusable bundle node", () => {
    const bundle = bundleFromSelection({
      label: "Night push",
      nodes: [
        { type: "moodboard", data: { lookId: "mb:mbd_1" } },
        { type: "camera", data: { cameraId: "push-in" } },
        { type: "prompt", data: { prompt: "Maya turns" } },
      ],
    });
    assert.equal(bundle.operator, "bundle");
    assert.equal(bundle.lookId, "mb:mbd_1");
    assert.equal(bundle.cameraId, "push-in");
    assert.match(String(bundle.prompt), /Maya turns/);
  });

  it("labels mix sockets A/B until something is wired, then Camera/Look/Mix/Prompt", () => {
    assert.equal(imagineMixSocketLabel({ slot: "A" }), "A");
    assert.equal(imagineMixSocketLabel({ slot: "B", sourceType: null }), "B");
    assert.equal(imagineMixSocketLabel({ slot: "A", sourceType: "camera", sourceHandle: "camera" }), "Camera A");
    assert.equal(imagineMixSocketLabel({ slot: "B", sourceType: "camera", sourceHandle: "camera" }), "Camera B");
    assert.equal(imagineMixSocketLabel({ slot: "A", sourceType: "moodboard", sourceHandle: "look" }), "Look A");
    assert.equal(imagineMixSocketLabel({ slot: "B", sourceType: "moodboard", sourceHandle: "look" }), "Look B");
    assert.equal(imagineMixSocketLabel({ slot: "A", sourceType: "mix", sourceHandle: "camera" }), "Mix A");
    assert.equal(imagineMixSocketLabel({ slot: "B", sourceType: "mix", sourceHandle: "look" }), "Mix B");
    assert.equal(imagineMixSocketLabel({ slot: "A", sourceType: "prompt", sourceHandle: "prompt" }), "Prompt A");
    assert.equal(
      imagineMixSocketLabel({ slot: "B", sourceType: "custom", sourceHandle: "look" }),
      "Look B",
    );
  });
});
