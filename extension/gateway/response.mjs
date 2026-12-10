import { normalizeEvent, safeSummary } from "./protocol.mjs";

export default async function* response(context, next) {
  const state = { seen: 0, terminal: false };
  if (context?.config?.enabled === false) {
    yield* next();
    return;
  }
  try {
    for await (const event of next()) {
      let output = event;
      try {
        output = normalizeEvent(event, state);
        if (context?.config?.debug) context.extension?.log?.(safeSummary(output));
      } catch {
        output = event;
      }
      yield output;
    }
  } catch {
    return;
  }
}
