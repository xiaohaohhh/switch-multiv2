use std::{fs, time::Duration};

use codex_plus_core::{
    codex_sqlite::default_codex_home_dir,
    extension_history,
    models::{ExportStatus, SessionRef},
    paths::default_app_state_dir,
    protocol_proxy::{ForcedRelay, ProxySessionHeaders, open_responses_proxy_request_for_relay},
    settings::{RelayMode, RelayProfile, RelayProtocol},
};
use codex_plus_data::export_markdown_from_paths;
use rusqlite::Connection;
use serde_json::{Value, json};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::TcpListener,
    time::timeout,
};

#[ctor::ctor]
fn enter_test_sandbox() {
    codex_plus_core::test_sandbox::enter();
    // The constructor runs before the test runtime spawns threads.
    unsafe { std::env::set_var("CODEX_PLUS_PROXY", "direct") };
}

const ORIGINAL: &str =
    r#"{"error":{"code":"invalid_encrypted_content","message":"original fixture rejection"}}"#;
const REPLAY: &str =
    r#"{"error":{"code":"model_not_found","message":"different fixture rejection"}}"#;
const QUESTION: &str = "Previously saved user question";
const ANSWER: &str = "Previously saved assistant answer";
const CIPHERTEXT: &str = "synthetic-opaque-fixture";

#[tokio::test]
async fn exhausted_recovery_preserves_saved_session_and_markdown_export() {
    let home = default_codex_home_dir();
    let state = default_app_state_dir();
    let sandbox = codex_plus_core::test_sandbox::root().unwrap();
    assert!(home.starts_with(sandbox) && state.starts_with(sandbox));
    fs::create_dir_all(&home).unwrap();
    let saved = tempfile::tempdir_in(&home).unwrap();
    let thread = "e6a60201-1188-4f6f-90c6-b95d9091889f";
    let db_path = home.join("state_5.sqlite");
    let rollout = saved.path().join("rollout.jsonl");
    let input = json!([
        {"type":"message","role":"user","content":[{"type":"input_text","text":QUESTION}]},
        {"type":"reasoning","id":"rs_fixture","summary":[{"type":"summary_text","text":"Kept summary"}],"encrypted_content":CIPHERTEXT},
        {"type":"message","role":"assistant","content":[{"type":"output_text","text":ANSWER}]}
    ]);
    let contents = input
        .as_array()
        .unwrap()
        .iter()
        .map(|item| {
            format!(
                "{}\n",
                json!({
                    "type":"response_item", "timestamp":"2026-05-10T13:12:06Z", "payload":item
                })
            )
        })
        .collect::<String>();
    fs::write(&rollout, &contents).unwrap();
    let db = Connection::open(&db_path).unwrap();
    db.execute_batch("CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, title TEXT);")
        .unwrap();
    db.execute(
        "INSERT INTO threads VALUES (?1, ?2, ?3)",
        (thread, rollout.to_str().unwrap(), "Saved fixture"),
    )
    .unwrap();
    drop(db);
    let initial_index = fs::read(&db_path).unwrap();
    let payload = json!({"method":"readSession","params":{"id":thread}});
    let session = SessionRef::new(thread, "Saved fixture").unwrap();
    let before_read = extension_history::route_at(&home, &payload).unwrap();
    let before_export = export_markdown_from_paths([db_path.clone()], &session);
    assert_eq!(before_export.status, ExportStatus::Exported);
    let markdown = before_export.markdown.unwrap();
    assert!(
        markdown.contains(QUESTION) && markdown.contains(ANSWER) && !markdown.contains(CIPHERTEXT)
    );

    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let base_url = format!("http://{}/v1", listener.local_addr().unwrap());
    let (finished, done) = tokio::sync::oneshot::channel();
    let relay = tokio::spawn(async move {
        let mut attempts = Vec::new();
        for error in [ORIGINAL, REPLAY, REPLAY, REPLAY] {
            let (mut connection, _) = listener.accept().await.unwrap();
            let mut bytes = Vec::new();
            let request = loop {
                let mut chunk = [0; 4096];
                let size = connection.read(&mut chunk).await.unwrap();
                assert!(size > 0 && bytes.len() < 64 * 1024);
                bytes.extend_from_slice(&chunk[..size]);
                if let Some(end) = bytes.windows(4).position(|part| part == b"\r\n\r\n")
                    && let Ok(value) = serde_json::from_slice::<Value>(&bytes[end + 4..])
                {
                    break value;
                }
            };
            attempts.push(request);
            connection.write_all(format!(
                "HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{error}",
                error.len()
            ).as_bytes()).await.unwrap();
        }
        tokio::select! {
            biased;
            request = listener.accept() => panic!("Gateway exceeded recovery budget: {request:?}"),
            _ = done => {}
        }
        attempts
    });
    let mut response = timeout(
        Duration::from_secs(15),
        open_responses_proxy_request_for_relay(
            &json!({"model":"gpt-5.4","stream":true,"input":input}).to_string(),
            Default::default(),
            ForcedRelay {
                relay: RelayProfile {
                    id: "saved-session-fixture".into(),
                    protocol: RelayProtocol::Responses,
                    relay_mode: RelayMode::PureApi,
                    base_url,
                    api_key: "local-fixture-only".into(),
                    ..Default::default()
                },
                upstream_model: None,
                auto_retry: false,
                gateway_retry: None,
            },
            None,
            "/v1/responses",
            ProxySessionHeaders {
                thread_id: Some(thread),
                ..Default::default()
            },
            None,
        ),
    )
    .await
    .unwrap()
    .unwrap();
    assert_eq!(response.status_code, 400);
    assert_eq!(response.read_body().await.unwrap(), ORIGINAL.as_bytes());
    finished.send(()).unwrap();
    let attempts = timeout(Duration::from_secs(2), relay)
        .await
        .unwrap()
        .unwrap();
    let original_items = attempts[0]["input"].as_array().unwrap();
    let mut portable_items = original_items.clone();
    let reason = portable_items
        .iter_mut()
        .find(|item| item["type"] == "reasoning")
        .unwrap();
    assert_eq!(
        reason
            .as_object_mut()
            .unwrap()
            .remove("encrypted_content")
            .unwrap(),
        CIPHERTEXT
    );
    for replay in &attempts[1..] {
        assert_eq!(replay["input"], json!(portable_items));
    }

    assert!(!state.join("portable-mode-v1").join(thread).exists());
    assert_eq!(fs::read(&db_path).unwrap(), initial_index);
    assert_eq!(fs::read_to_string(&rollout).unwrap(), contents);
    let after_read = extension_history::route_at(&home, &payload).unwrap();
    assert_eq!(after_read, before_read);
    let events = after_read["result"]["events"].as_array().unwrap();
    assert!(
        events
            .iter()
            .any(|event| event["type"] == "user/message" && event["data"]["text"] == QUESTION)
    );
    assert!(
        events
            .iter()
            .any(|event| event["type"] == "assistant/message" && event["data"]["text"] == ANSWER)
    );
    let after_export = export_markdown_from_paths([db_path], &session);
    assert_eq!(after_export.status, ExportStatus::Exported);
    assert_eq!(after_export.markdown.as_deref(), Some(markdown.as_str()));
}
