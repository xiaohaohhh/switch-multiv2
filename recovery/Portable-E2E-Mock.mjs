// Scripted loopback Responses fixture for Test-PortableMessageLive.ps1.
import http from "node:http";
import { gunzipSync, brotliDecompressSync, inflateSync } from "node:zlib";

const markers = ["PORTABLE_WIRE_CHILD_OK", "PARENT_MESSAGE_TOKEN_7K", "FOLLOWUP_TOKEN_9M"];
const delays = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const toolsToLog = new Set(["spawn_agent", "send_message", "followup_task"]);
const childModel = process.env.PORTABLE_E2E_CHILD_MODEL ?? "agnes-2.5-flash";
const port = Number(process.env.PORTABLE_E2E_PROXY_PORT ?? "18763");
const expectUnknown = process.env.PORTABLE_E2E_EXPECT_UNKNOWN === "1";
let sequence = 0;
let childRuns = 0;
const seen = new Set();

function walk(value, visit) {
  if (!value || typeof value !== "object") return;
  visit(value);
  for (const item of Object.values(value)) walk(item, visit);
}

function toolOutput(input, id) {
  const output = input.find((item) => item.type === "function_call_output" && item.call_id === id);
  if (!output) return null;
  const match = JSON.stringify(output.output).match(/[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}/i);
  if (!match) throw new Error(`Preparation did not return a profile for ${id}`);
  return match[0];
}

function call(id, name, args) {
  return { type: "function_call", call_id: id, name, namespace: "agents", arguments: JSON.stringify(args) };
}

function text(id, content) {
  return { type: "message", role: "assistant", id, content: [{ type: "output_text", text: content }] };
}

async function respond(body) {
  const input = body.input ?? [];
  const user = input.filter((item) => item.type === "message" && item.role === "user");
  if (expectUnknown) {
    if (body.model === childModel) throw new Error("Unknown target unexpectedly spawned");
    if (!seen.has("prepare_unknown")) {
      seen.add("prepare_unknown");
      return call("prepare_unknown", "prepare_agent_spawn", {
        task_name: "wire_child", agent_type: "worker", fork_turns: "none",
      });
    }
    const denial = input.find((item) => item.type === "function_call_output" && item.call_id === "prepare_unknown");
    if (!JSON.stringify(denial?.output ?? "").includes("does not explicitly accept plaintext collaboration")) {
      throw new Error("Unknown target preparation was not rejected");
    }
    return text("msg_unknown", "UNKNOWN_TARGET_RETAINED_ENCRYPTED");
  }
  if (body.model === childModel) {
    const contents = JSON.stringify(user);
    if (contents.includes(markers[1]) && contents.includes(markers[2])) {
      childRuns = 2;
      return text("msg_child_2", `${markers[1]} ${markers[2]}`);
    }
    if (!contents.includes(markers[0])) throw new Error("Missing initial child user input");
    childRuns = Math.max(childRuns, 1);
    return text("msg_child_1", markers[0]);
  }
  const resumed = JSON.stringify(user).includes("Continue the transport test");
  const steps = resumed ? [
    ["target", "prepare_agent_target", { target: "/root/wire_child" }],
    ["queued", "send_message_plaintext", () => ({ profile: toolOutput(input, "target"), message: markers[1] })],
    ["followup", "followup_task_plaintext", () => ({ profile: toolOutput(input, "target"), message: `Reply with queued token followed by ${markers[2]}.` })],
  ] : [
    ["prepare", "prepare_agent_spawn", { task_name: "wire_child", agent_type: "worker", fork_turns: "none" }],
    ["spawn", "spawn_agent_plaintext", () => ({ profile: toolOutput(input, "prepare"), message: `Reply with exactly ${markers[0]}.` })],
  ];
  for (const [id, name, args] of steps) {
    if (seen.has(id)) continue;
    seen.add(id);
    return call(id, name, typeof args === "function" ? args() : args);
  }
  for (let i = 0; childRuns < (resumed ? 2 : 1) && i < 100; i++) await delays(200);
  await delays(1500);
  return text(`msg_parent_${resumed ? 2 : 1}`, resumed ? `${markers[1]} ${markers[2]}` : `${markers[0]} /root/wire_child`);
}

http.createServer(async (req, res) => {
  if (req.method !== "POST" || req.url !== "/v1/responses") {
    res.writeHead(404).end();
    return;
  }
  try {
    const chunks = [];
    for await (const chunk of req) chunks.push(chunk);
    const buffer = Buffer.concat(chunks);
    const decode = { gzip: gunzipSync, br: brotliDecompressSync, deflate: inflateSync };
    const body = JSON.parse((decode[req.headers["content-encoding"]]?.(buffer) ?? buffer).toString());
    const id = `resp_${++sequence}`;
    const tools = [];
    const inspect = (value) => {
      if (typeof value.name !== "string" || !toolsToLog.has(value.name.replace(/_plaintext$/, ""))) return;
      tools.push({
        name: value.name,
        messageEncrypted: value.parameters?.properties?.message?.encrypted === true,
        boundProfiles: value.parameters?.properties?.profile?.enum?.length ?? 0,
      });
    };
    walk(body.tools, inspect);
    for (const item of body.input ?? []) {
      if (item.type === "additional_tools") walk(item.tools, inspect);
    }
    console.log(JSON.stringify({ event: "request", model: body.model, tools, input: (body.input ?? []).map((item) => ({
      type: item.type,
      role: item.role,
      contentTypes: Array.isArray(item.content) ? item.content.map((part) => part.type) : [],
      hasEncryptedContent: item.encrypted_content != null || (Array.isArray(item.content) && item.content.some((part) => part.type === "encrypted_content")),
      markers: markers.filter((marker) => JSON.stringify(item).includes(marker)),
    })) }));
    const item = await respond(body);
    const response = { id, usage: { input_tokens: 0, output_tokens: 0, total_tokens: 0 } };
    res.writeHead(200, { "content-type": "text/event-stream" });
    for (const event of [{ type: "response.created", response }, { type: "response.output_item.done", item }, { type: "response.completed", response }]) {
      res.write(`data: ${JSON.stringify(event)}\n\n`);
    }
    res.end();
  } catch (error) {
    console.error(error.message);
    res.writeHead(500, { "content-type": "application/json" }).end(JSON.stringify({ error: { code: "mock_invariant" } }));
  }
}).listen(port, "127.0.0.1", () => console.log("Local fixture ready"));
