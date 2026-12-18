// Loopback-only SSE fixture for the Windows desktop recovery smoke test.
import http from "node:http";
import * as zlib from "node:zlib";
const retryAfterSeconds = Number(process.argv[2] ?? "0");
const event = (value) => `data: ${JSON.stringify(value)}\n\n`;
const completed = event({ type: "response.completed", response: {
  id: "resp_desktop_fixture", status: "completed", output: [],
} });
const failure = event({ type: "response.failed", response: {
  id: "resp_desktop_original", error: { code: "invalid_encrypted_content" },
} });
const server = http.createServer(async (req, res) => {
  if (req.method === "GET" && req.url.endsWith("/models")) {
    res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify({
      object: "list", data: [{ id: "gpt-5.4", object: "model" }],
    }));
    return;
  }
  if (req.method !== "POST" || req.url !== "/v1/responses") {
    console.error(`Unexpected fixture route: ${req.method} ${req.url}`);
    res.writeHead(404).end();
    return;
  }
  try {
    const data = [];
    for await (const chunk of req) data.push(chunk);
    const bytes = Buffer.concat(data);
    const decode = {
      gzip: zlib.gunzipSync, deflate: zlib.inflateSync, br: zlib.brotliDecompressSync,
      zstd: zlib.zstdDecompressSync,
    }[req.headers["content-encoding"]];
    const request = JSON.parse((decode ? decode(bytes) : bytes).toString());
    const reasoning = request.input.find((item) => item.type === "reasoning" && item.id === "rs_desktop");
    const user = request.input.find((item) => item.type === "message" && item.role === "user");
    if (!reasoning?.summary?.some((part) => part.type === "summary_text" && part.text === "desktop-reasoning-summary-fixture")
        || !user?.content?.some((part) => part.type === "input_text" && part.text === "desktop-user-message-fixture")) {
      throw new Error("Safe history was changed");
    }
    const original = Object.hasOwn(reasoning, "encrypted_content");
    if (original && reasoning.encrypted_content !== "fixture-ciphertext") throw new Error("Wrong original ciphertext");
    const thread = req.headers["thread-id"] ?? "";
    const receivedAt = performance.now();
    const headers = { "content-type": "text/event-stream" };
    if (original && retryAfterSeconds > 0) headers["retry-after"] = String(retryAfterSeconds);
    res.writeHead(200, headers);
    if (original) {
      res.write(event({ type: "response.created", response: { id: "resp_desktop_original" } }));
      res.write(event({ type: "response.output_text.delta", delta: "discard partial fixture output" }));
      // Put the error beyond the default one-second first-output commit window.
      await new Promise((resolve) => setTimeout(resolve, 1800));
      process.stdout.write(`${JSON.stringify({ original, thread, receivedAt, failedAt: performance.now() })}\n`);
      res.end(failure);
    } else {
      process.stdout.write(`${JSON.stringify({ original, thread, receivedAt })}\n`);
      res.end(completed);
    }
  } catch (error) {
    console.error(`Fixture request failed: ${error.name}: ${error instanceof SyntaxError ? "invalid JSON" : error.message}`);
    res.writeHead(500).end();
  }
});
server.listen(0, "127.0.0.1", () => console.log(`READY ${server.address().port}`));
