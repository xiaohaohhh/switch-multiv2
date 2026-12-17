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
    if !request
        .get("input")?
        .as_array()?
        .iter()
        .any(eligible)
    {
        return None;
    }
    let mut outbound = request.clone();
    for item in outbound.get_mut("input")?.as_array_mut()? {
        if eligible(item) {
            item.as_object_mut()?.remove("encrypted_content");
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
    fn preserves_opaque_function_output_parts_and_declines_tool_only_recovery() {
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
        assert!(portable_history(&request).is_none());
        let mut mixed = request.clone();
        mixed["input"].as_array_mut().unwrap().push(
            json!({"type": "reasoning", "encrypted_content": "reasoning-only"})
        );
        let portable = portable_history(&mixed).unwrap();
        assert_eq!(
            &portable["input"].as_array().unwrap()[..4],
            request["input"].as_array().unwrap()
        );
        assert!(portable["input"][4].get("encrypted_content").is_none());
    }
}
