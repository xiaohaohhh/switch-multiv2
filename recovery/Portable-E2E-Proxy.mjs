import http from "node:http";
import https from "node:https";
import { brotliDecompressSync, gunzipSync, inflateSync } from "node:zlib";

const maxBodyBytes = 8 * 1024 * 1024;
const upstreamBase = new URL(requiredEnv("PORTABLE_E2E_UPSTREAM_BASE_URL"));
const port = Number(process.env.PORTABLE_E2E_PROXY_PORT ?? "18763");
if (upstreamBase.protocol !== "https:") {
  throw new Error("The upstream must use HTTPS");
}

function requiredEnv(name) {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is required`);
  return value;
}

function safeRequestSummary(request, rawBody, requestId) {
  let body = rawBody;
  try {
    const encoding = request.headers["content-encoding"];
    const options = { maxOutputLength: maxBodyBytes };
    if (encoding === "gzip") body = gunzipSync(body, options);
    else if (encoding === "deflate") body = inflateSync(body, options);
    else if (encoding === "br") body = brotliDecompressSync(body, options);
    const json = JSON.parse(body.toString("utf8"));
    const inputs = Array.isArray(json.input) ? json.input : [];
    const tools = [];
    const visit = (value) => {
      if (!value || typeof value !== "object") return;
      if (typeof value.name === "string" &&
          ["spawn_agent", "send_message", "followup_task",
            "spawn_agent_plaintext", "send_message_plaintext",
            "followup_task_plaintext"].includes(value.name)) {
        tools.push({
          name: value.name,
          messageEncrypted: value.parameters?.properties?.message?.encrypted === true,
          boundProfiles: value.parameters?.properties?.profile?.enum?.length ?? 0,
        });
      }
      if (Array.isArray(value)) value.forEach(visit);
      else Object.values(value).forEach(visit);
    };
    visit(json.tools);
    for (const item of inputs) {
      if (item?.type === "additional_tools") visit(item.tools);
    }
    console.log(JSON.stringify({
      event: "request",
      requestId,
      model: json.model,
      stream: json.stream === true,
      tools,
      input: inputs.map((item) => ({
        type: item?.type,
        role: item?.role,
        contentTypes: Array.isArray(item?.content)
          ? item.content.map((part) => part?.type)
          : undefined,
        outputTypes: Array.isArray(item?.output)
          ? item.output.map((part) => part?.type)
          : undefined,
        hasEncryptedContent: item?.encrypted_content != null ||
          (Array.isArray(item?.content) && item.content.some((part) => part?.type === "encrypted_content")) ||
          (Array.isArray(item?.output) && item.output.some((part) => part?.type === "encrypted_content")),
        markers: [
          "CHILD_INITIAL_OK",
          "PARENT_MESSAGE_TOKEN_7K",
          "FOLLOWUP_TOKEN_9M",
          "PORTABLE_WIRE_CHILD_OK",
        ].filter((marker) => JSON.stringify(item).includes(marker)),
      })),
    }));
  } catch {
    console.log(JSON.stringify({ event: "request", requestId, body: "unparsed", bytes: rawBody.length }));
  }
}

let nextRequestId = 0;
const server = http.createServer((request, response) => {
  const requestId = ++nextRequestId;
  const incoming = new URL(request.url ?? "/", "http://127.0.0.1");
  if (request.method !== "POST" || incoming.pathname !== `${upstreamBase.pathname.replace(/\/$/, "")}/responses`) {
    response.writeHead(404).end();
    return;
  }
  const chunks = [];
  let size = 0;
  request.on("data", (chunk) => {
    size += chunk.length;
    if (size <= maxBodyBytes) chunks.push(chunk);
    else if (!response.headersSent) response.writeHead(413).end();
  });
  request.on("end", () => {
    if (size > maxBodyBytes) return;
    const body = Buffer.concat(chunks);
    safeRequestSummary(request, body, requestId);
    const target = new URL(upstreamBase);
    target.pathname = incoming.pathname;
    target.search = incoming.search;
    const headers = { ...request.headers };
    delete headers.host;
    delete headers.connection;
    delete headers["content-length"];
    headers.host = target.host;

    const upstreamRequest = https.request(target, {
      method: request.method,
      headers,
    }, (upstreamResponse) => {
      response.statusCode = upstreamResponse.statusCode ?? 502;
      for (const name of ["content-type", "cache-control", "retry-after"]) {
        const value = upstreamResponse.headers[name];
        if (value != null) response.setHeader(name, value);
      }
      console.log(JSON.stringify({
        event: "response",
        requestId,
        status: response.statusCode,
        path: target.pathname,
      }));
      upstreamResponse.pipe(response);
    });
    upstreamRequest.on("error", () => {
      console.log(JSON.stringify({ event: "proxy_error", requestId }));
      if (!response.headersSent) response.writeHead(502);
      response.end();
    });
    upstreamRequest.end(body);
  });
});

server.listen(port, "127.0.0.1", () => {
  console.log(`Portable E2E forwarder listening on 127.0.0.1:${port}`);
});
