use axum::{
    Json, Router,
    extract::OriginalUri,
    http::StatusCode,
    routing::{get, post},
};
use serde_json::{Value, json};
use std::sync::{Arc, Mutex};
use tokio::{net::TcpListener, process::Command};

async fn spawn_api(router: Router) -> String {
    let listener = TcpListener::bind("127.0.0.1:0").await.expect("listener");
    let address = listener.local_addr().expect("address");
    tokio::spawn(async move { axum::serve(listener, router).await.expect("server") });
    format!("http://{address}")
}

async fn run_cli(endpoint: &str, args: &[&str]) -> std::process::Output {
    Command::new(env!("CARGO_BIN_EXE_mpaka"))
        .arg("--endpoint")
        .arg(endpoint)
        .args(args)
        .env("MPAKA_API_KEY", "test-api-key")
        .env_remove("MPAKA_API_TIMEOUT_SECONDS")
        .output()
        .await
        .expect("run mpaka")
}

#[tokio::test]
async fn failed_environment_wait_prints_json_and_exits_nonzero() {
    let id = "00000000-0000-0000-0000-000000000001";
    let router = Router::new().route(
        &format!("/v1/environments/{id}"),
        get(|| async {
            Json(json!({
                "id": "00000000-0000-0000-0000-000000000001",
                "status": "failed",
                "error": "package installation failed"
            }))
        }),
    );
    let endpoint = spawn_api(router).await;

    let output = run_cli(
        &endpoint,
        &[
            "environments",
            "wait",
            id,
            "--json",
            "--wait-timeout-ms",
            "1000",
        ],
    )
    .await;

    assert!(!output.status.success());
    let response: Value = serde_json::from_slice(&output.stdout).expect("structured stdout");
    assert_eq!(response["status"], "failed");
    assert_eq!(response["error"], "package installation failed");
    assert!(String::from_utf8_lossy(&output.stderr).contains("environment build failed"));
}

#[tokio::test]
async fn environment_list_sends_explicit_pagination_parameters() {
    let request_uri = Arc::new(Mutex::new(None));
    let handler_uri = Arc::clone(&request_uri);
    let router = Router::new().route(
        "/v1/environments",
        get(move |uri: OriginalUri| {
            *handler_uri.lock().expect("request uri lock") = Some(uri.0.to_string());
            async { Json(json!({"items": [], "page": 3, "page_size": 40})) }
        }),
    );
    let endpoint = spawn_api(router).await;

    let output = run_cli(
        &endpoint,
        &[
            "environments",
            "list",
            "--json",
            "--page",
            "3",
            "--page-size",
            "40",
        ],
    )
    .await;

    assert!(output.status.success());
    assert_eq!(
        request_uri.lock().expect("request uri lock").as_deref(),
        Some("/v1/environments?page=3&page_size=40")
    );
    let response: Value = serde_json::from_slice(&output.stdout).expect("structured stdout");
    assert_eq!(response["page"], 3);
    assert_eq!(response["page_size"], 40);
}

#[tokio::test]
async fn environment_list_sends_api_pagination_defaults() {
    let request_uri = Arc::new(Mutex::new(None));
    let handler_uri = Arc::clone(&request_uri);
    let router = Router::new().route(
        "/v1/environments",
        get(move |uri: OriginalUri| {
            *handler_uri.lock().expect("request uri lock") = Some(uri.0.to_string());
            async { Json(json!({"items": [], "page": 1, "page_size": 25})) }
        }),
    );
    let endpoint = spawn_api(router).await;

    let output = run_cli(&endpoint, &["environments", "list", "--json"]).await;

    assert!(output.status.success());
    assert_eq!(
        request_uri.lock().expect("request uri lock").as_deref(),
        Some("/v1/environments?page=1&page_size=25")
    );
}

#[tokio::test]
async fn creates_node_environment_and_submits_javascript_with_the_same_id() {
    let package_json_path =
        std::env::temp_dir().join(format!("mpaka-cli-{}-package.json", std::process::id()));
    let package_lock_path = std::env::temp_dir().join(format!(
        "mpaka-cli-{}-package-lock.json",
        std::process::id()
    ));
    std::fs::write(
        &package_json_path,
        r#"{"name":"fixture","version":"1.0.0","dependencies":{"left-pad":"1.3.0"}}"#,
    )
    .expect("write package.json");
    std::fs::write(&package_lock_path, r#"{"name":"fixture","version":"1.0.0","lockfileVersion":3,"packages":{"":{"name":"fixture","version":"1.0.0","dependencies":{"left-pad":"1.3.0"}},"node_modules/left-pad":{"version":"1.3.0","resolved":"https://registry.npmjs.org/left-pad/-/left-pad-1.3.0.tgz","integrity":"sha512-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa=="}}}"#).expect("write package-lock.json");
    let observed_environment = Arc::new(Mutex::new(None::<Value>));
    let observed_execution = Arc::new(Mutex::new(None::<Value>));
    let environment_capture = Arc::clone(&observed_environment);
    let execution_capture = Arc::clone(&observed_execution);
    let router = Router::new()
        .route("/v1/environments", post(move |Json(body): Json<Value>| {
            *environment_capture.lock().expect("environment capture") = Some(body);
            async { (StatusCode::ACCEPTED, Json(json!({"id":"00000000-0000-0000-0000-000000000002","language":"node","status":"queued"}))) }
        }))
        .route("/v1/executions", post(move |Json(body): Json<Value>| {
            let language = body.get("language").cloned().unwrap_or_else(|| json!("python"));
            *execution_capture.lock().expect("execution capture") = Some(body);
            async move { (StatusCode::ACCEPTED, Json(json!({"id":"00000000-0000-0000-0000-000000000003","status":"queued","language":language,"timeout_ms":3000,"memory_mb":128,"vcpu_count":1,"created_at":"2026-12-04T00:00:00Z","finished_at":null,"stdout":"","stderr":"","exit_code":null,"mode":"firecracker"}))) }
        }));
    let endpoint = spawn_api(router).await;
    let created = run_cli(
        &endpoint,
        &[
            "environments",
            "create",
            "--language",
            "node",
            "--package-json",
            package_json_path.to_str().unwrap(),
            "--package-lock",
            package_lock_path.to_str().unwrap(),
            "--idempotency-key",
            "node-cli-create",
            "--json",
        ],
    )
    .await;
    assert!(
        created.status.success(),
        "{}",
        String::from_utf8_lossy(&created.stderr)
    );
    let environment: Value = serde_json::from_slice(&created.stdout).expect("environment JSON");
    assert_eq!(environment["id"], "00000000-0000-0000-0000-000000000002");
    assert_eq!(
        observed_environment
            .lock()
            .expect("environment capture")
            .as_ref()
            .unwrap()["package_json"]["name"],
        "fixture"
    );

    let source_path = std::env::temp_dir().join(format!("mpaka-cli-{}.mjs", std::process::id()));
    std::fs::write(&source_path, "import 'left-pad'; console.log('ok')").expect("write source");
    let execution = run_cli(
        &endpoint,
        &[
            "run",
            "--language",
            "javascript",
            "--file",
            source_path.to_str().unwrap(),
            "--environment",
            "00000000-0000-0000-0000-000000000002",
            "--async",
            "--idempotency-key",
            "node-cli-run",
            "--json",
        ],
    )
    .await;
    assert!(
        execution.status.success(),
        "{}",
        String::from_utf8_lossy(&execution.stderr)
    );
    let request: Value = serde_json::from_slice(&execution.stdout).expect("execution JSON");
    assert_eq!(request["language"], "javascript");
    let body = observed_execution
        .lock()
        .expect("execution capture")
        .clone()
        .expect("execution request captured");
    assert_eq!(body["language"], "javascript");
    assert_eq!(
        body["environment_id"],
        "00000000-0000-0000-0000-000000000002"
    );
    let typescript_path =
        std::env::temp_dir().join(format!("mpaka-cli-{}.mts", std::process::id()));
    std::fs::write(
        &typescript_path,
        "const value: string = 'ok'; console.log(value)",
    )
    .expect("write TypeScript source");
    let typescript = run_cli(
        &endpoint,
        &[
            "run",
            "--language",
            "typescript",
            "--file",
            typescript_path.to_str().unwrap(),
            "--environment",
            "00000000-0000-0000-0000-000000000002",
            "--async",
            "--idempotency-key",
            "node-cli-typescript",
            "--json",
        ],
    )
    .await;
    assert!(
        typescript.status.success(),
        "{}",
        String::from_utf8_lossy(&typescript.stderr)
    );
    let result: Value =
        serde_json::from_slice(&typescript.stdout).expect("TypeScript execution JSON");
    assert_eq!(result["language"], "typescript");
    let body = observed_execution
        .lock()
        .expect("execution capture")
        .clone()
        .expect("TypeScript request captured");
    assert_eq!(body["language"], "typescript");
    assert_eq!(
        body["environment_id"],
        "00000000-0000-0000-0000-000000000002"
    );
    std::fs::remove_file(typescript_path).expect("remove TypeScript source");
    std::fs::remove_file(package_json_path).expect("remove package.json");
    std::fs::remove_file(package_lock_path).expect("remove package-lock.json");
    std::fs::remove_file(source_path).expect("remove source");
}
