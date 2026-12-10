const COLLABORATION_NAMES = new Set(["spawn_agent", "send_message"]);
const SENSITIVE_KEYS = new Set(["encrypted_content", "encrypted_function_args"]);

export function isObject(value) {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function isCollaborationFunctionName(value) {
  return typeof value === "string" && COLLABORATION_NAMES.has(value);
}

export function isMultiAgentValue(value) {
  if (Array.isArray(value)) return value.some(isMultiAgentValue);
  if (!isObject(value)) return false;
  if (Object.keys(value).some((key) => SENSITIVE_KEYS.has(key) || key === "agent_message")) return true;
  if (isCollaborationFunctionName(value.name) || isCollaborationFunctionName(value.function?.name)) return true;
  return Object.values(value).some(isMultiAgentValue);
}

export function clonePreservingUnknown(value) {
  if (Array.isArray(value)) return value.map(clonePreservingUnknown);
  if (!isObject(value)) return value;
  const out = {};
  for (const [key, child] of Object.entries(value)) out[key] = clonePreservingUnknown(child);
  return out;
}

export function normalizeRequest(body) {
  if (!isObject(body)) return body;
  return clonePreservingUnknown(body);
}

function eventType(event) {
  return isObject(event) && typeof event.type === "string" ? event.type : "";
}

function itemHasAgentMessage(item) {
  return isObject(item) && (typeof item.agent_message === "string" || item.agent_message !== undefined);
}

export function normalizeEvent(event, state) {
  if (!isObject(event)) return event;
  const out = clonePreservingUnknown(event);
  const type = eventType(out);
  const item = out.item;
  if (itemHasAgentMessage(item) && out.agent_message === undefined) out.agent_message = item.agent_message;
  if (out.encrypted_content === undefined && isObject(item) && item.encrypted_content !== undefined) out.encrypted_content = item.encrypted_content;
  if (out.encrypted_function_args === undefined && isObject(item) && item.encrypted_function_args !== undefined) out.encrypted_function_args = item.encrypted_function_args;
  if (type === "response.output_item.done" && isObject(out.item)) {
    const itemType = out.item.type;
    if (itemType === "function_call" || itemType === "function_call_output") {
      if (out.item.encrypted_function_args === undefined && out.encrypted_function_args !== undefined) out.item.encrypted_function_args = out.encrypted_function_args;
    }
  }
  state.seen += 1;
  if (type === "response.completed" || type === "response.failed" || type === "response.incomplete") state.terminal = true;
  return out;
}

export function safeSummary(event) {
  if (!isObject(event)) return { type: typeof event };
  return { type: typeof event.type === "string" ? event.type : "unknown" };
}
