// SPDX-License-Identifier: AGPL-3.0-only

use serde_json::Value;

pub fn portable_history(request: &Value) -> Option<Value> {
    if request
        .get("previous_response_id")
        .is_some_and(|id| !id.is_null())
    {
        return None;
    }
    let eligible = |item: &Value| {
        item.get("type").and_then(Value::as_str) == Some("reasoning")
            && item
                .get("encrypted_content")
                .and_then(Value::as_str)
                .is_some_and(|value| !value.is_empty())
    };
    let function_output_has_opaque_item = |item: &Value| {
        item.get("type").and_then(Value::as_str) == Some("function_call_output")
            && item
                .get("output")
                .and_then(Value::as_array)
                .is_some_and(|parts| {
                    parts.iter().any(|part| {
                        part.get("type").and_then(Value::as_str) == Some("encrypted_content")
                            && part
                                .get("encrypted_content")
                                .and_then(Value::as_str)
                                .is_some_and(|value| !value.is_empty())
                    })
                })
    };
    if !request
        .get("input")?
        .as_array()?
        .iter()
        .any(|item| eligible(item) || function_output_has_opaque_item(item))
    {
        return None;
    }
    let mut outbound = request.clone();
    for item in outbound.get_mut("input")?.as_array_mut()? {
        if eligible(item) {
            item.as_object_mut()?.remove("encrypted_content");
        }
        if function_output_has_opaque_item(item) {
            let output = item.get_mut("output")?.as_array_mut()?;
            output.retain(|part| {
                !(part.get("type").and_then(Value::as_str) == Some("encrypted_content")
                    && part
                        .get("encrypted_content")
                        .and_then(Value::as_str)
                        .is_some_and(|value| !value.is_empty()))
            });
        }
    }
    Some(outbound)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn removes_only_direct_reasoning_ciphertext_from_an_outbound_copy() {
        let request = json!({
            "model": "example",
            "input": [
                {"type": "reasoning", "id": "rs_1", "encrypted_content": "opaque", "summary": [{"type": "summary_text", "text": "summary"}], "content": [{"type": "reasoning_text", "text": "reasoning"}]},
                {"type": "message", "role": "user", "content": "question"},
                {"type": "function_call", "call_id": "tool", "arguments": "{}"},
                {"type": "function_call_output", "call_id": "tool", "output": "result", "encrypted_content": "tool"},
                {"type": "compaction", "encrypted_content": "checkpoint"},
                {"type": "context_compaction", "encrypted_content": "checkpoint"},
                {"type": "agent_message", "encrypted_content": "collaboration"},
                {"type": "future_item", "encrypted_content": "unknown", "nested": {"type": "reasoning", "encrypted_content": "nested"}}
            ]
        });
        let portable = portable_history(&request).unwrap();
        assert_eq!(
            portable["input"][0],
            json!({"type": "reasoning", "id": "rs_1", "summary": [{"type": "summary_text", "text": "summary"}], "content": [{"type": "reasoning_text", "text": "reasoning"}]})
        );
        assert_eq!(
            portable["input"].as_array().unwrap()[1..],
            request["input"].as_array().unwrap()[1..]
        );
        assert_eq!(portable["model"], "example");
        assert_eq!(request["input"][0]["encrypted_content"], "opaque");
        assert!(portable_history(&portable).is_none());
    }

    #[test]
    fn declines_paginated_history_and_unsupported_opaque_shapes() {
        for request in [
            json!({"previous_response_id":"resp_1","input":[{"type":"reasoning","encrypted_content":"opaque"}]}),
            json!({"input":[{"type":"compaction","encrypted_content":"opaque"}]}),
            json!({"input":[{"type":"reasoning","encrypted_content":null}]}),
            json!({"input":[{"type":"reasoning","encrypted_content":""}]}),
            json!({"input":[{"type":"reasoning","encrypted_content":{"new_format":"opaque"}}]}),
            json!({"input":{"type":"reasoning","encrypted_content":"opaque"}}),
        ] {
            assert!(portable_history(&request).is_none());
        }
    }

    #[test]
    fn removes_only_opaque_function_output_parts() {
        let request = json!({
            "input": [
                {
                    "type": "function_call_output",
                    "call_id": "call_1",
                    "output": [
                        {"type": "input_text", "text": "visible result"},
                        {"type": "encrypted_content", "encrypted_content": "opaque-tool-result"},
                        {"type": "input_image", "image_url": "image"}
                    ]
                },
                {
                    "type": "function_call_output",
                    "call_id": "call_2",
                    "output": [{"type": "encrypted_content", "encrypted_content": ""}]
                },
                {"type": "compaction", "encrypted_content": "checkpoint"},
                {"type": "agent_message", "encrypted_content": "collaboration"}
            ]
        });
        let portable = portable_history(&request).unwrap();
        assert_eq!(
            portable["input"][0]["output"],
            json!([
                {"type": "input_text", "text": "visible result"},
                {"type": "input_image", "image_url": "image"}
            ])
        );
        assert_eq!(portable["input"][1], request["input"][1]);
        assert_eq!(portable["input"][2], request["input"][2]);
        assert_eq!(portable["input"][3], request["input"][3]);
        assert_eq!(
            request["input"][0]["output"][1]["encrypted_content"],
            "opaque-tool-result"
        );
    }
}
