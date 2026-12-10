import { normalizeRequest, isMultiAgentValue } from "./protocol.mjs";

export default function request(body, context) {
  try {
    if (context?.config?.enabled === false || !body || typeof body !== "object") return null;
    const result = normalizeRequest(body);
    if (context?.config?.debug && isMultiAgentValue(result)) context.extension?.log?.("MultiAgent V2 request detected");
    return result;
  } catch {
    return null;
  }
}
