import test from "node:test";
import assert from "node:assert/strict";
import { isMultiAgentValue, normalizeRequest, normalizeEvent } from "../gateway/protocol.mjs";

test("detects nested collaboration and encrypted fields without changing ordinary requests", () => {
  const request = { model: "opaque-model", input: [{ type: "function_call", name: "spawn_agent", encrypted_function_args: null }], extra: null };
  assert.equal(isMultiAgentValue(request), true);
  const copy = normalizeRequest(request);
  assert.deepEqual(copy, request);
  assert.notEqual(copy, request);
  assert.deepEqual(Object.keys(copy), Object.keys(request));
});

test("promotes item-level MultiAgent fields without dropping unknown fields", () => {
  const state = { seen: 0, terminal: false };
  const event = { type: "response.output_item.done", item: { type: "function_call", name: "send_message", encrypted_function_args: "opaque", vendor_field: 1 }, extra: [] };
  const output = normalizeEvent(event, state);
  assert.equal(output.encrypted_function_args, "opaque");
  assert.equal(output.item.vendor_field, 1);
  assert.deepEqual(output.extra, []);
  assert.equal(state.seen, 1);
});

test("handles duplicate, null, and terminal events", () => {
  const state = { seen: 0, terminal: false };
  assert.equal(normalizeEvent(null, state), null);
  normalizeEvent({ type: "response.completed", response: null }, state);
  normalizeEvent({ type: "response.completed", response: null }, state);
  assert.equal(state.seen, 2);
  assert.equal(state.terminal, true);
});
