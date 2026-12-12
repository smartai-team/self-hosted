// This goes in the runtime's instructions channel. Ticket contents remain user input.
export const factoryResultInstructions =
  "For this Factory step, return exactly one JSON object as the final assistant message. " +
  "Do not add a preamble, code fence, or trailing explanation. " +
  "Use outcome (complete, revise, or blocked), output (nonempty string), optional handoff (string), " +
  "and optional approved (boolean). Report blockers honestly. Never claim a step that did not run.";
