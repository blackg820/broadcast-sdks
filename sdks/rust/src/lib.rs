use reqwest::{Client, Method, Url, redirect::Policy};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use std::fmt;
use std::time::Duration;

pub const SDK_USER_AGENT: &str = "broadcast-sdk-rust/3.0.0";

pub struct BroadcastClient {
    base_url: String,
    api_key: String,
    max_get_retries: u32,
    http: Client,
}

impl fmt::Debug for BroadcastClient {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("BroadcastClient")
            .field("base_url", &self.base_url)
            .field("api_key", &"[REDACTED]")
            .finish()
    }
}

fn validate_base_url(raw: &str) -> Result<String, String> {
    let cleaned = raw.trim().trim_end_matches('/').to_string();
    let parsed = Url::parse(&cleaned).map_err(|_| "base_url must be a valid https:// URL".to_string())?;
    let scheme = parsed.scheme();
    if scheme != "https" && scheme != "http" {
        return Err("base_url must use https:// (or http:// for localhost only)".into());
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Err("base_url must not contain embedded credentials".into());
    }
    let host = parsed.host_str().ok_or("base_url must include a valid host")?.to_lowercase();
    if scheme == "http" && host != "127.0.0.1" && host != "localhost" && host != "[::1]" && host != "::1" {
        return Err("HTTPS is required for non-localhost base_url".into());
    }
    Ok(cleaned)
}

fn encode_segment(seg: &str) -> String {
    seg.bytes().map(|b| match b {
        b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => (b as char).to_string(),
        _ => format!("%{:02X}", b),
    }).collect()
}

impl BroadcastClient {
    pub fn new(api_key: impl Into<String>, base_url: impl Into<String>) -> Result<Self, String> {
        let key = api_key.into().trim().to_string();
        if key.is_empty() { return Err("API key required".into()); }
        let valid_url = validate_base_url(&base_url.into())?;
        let http = Client::builder()
            .timeout(Duration::from_secs(30))
            .redirect(Policy::none())
            .user_agent(SDK_USER_AGENT)
            .build()
            .map_err(|e| e.to_string())?;
        Ok(Self { base_url: valid_url, api_key: key, max_get_retries: 2, http })
    }

    pub async fn request(&self, method: Method, path: &str, body: Option<Value>, auth: bool) -> Result<Value, String> {
        let can_retry = method == Method::GET;
        let attempts = if can_retry { 1 + self.max_get_retries } else { 1 };
        for i in 0..attempts {
            let mut req = self.http.request(method.clone(), format!("{}{}", self.base_url, path))
                .header("Accept", "application/json");
            if auth { req = req.header("X-API-Key", &self.api_key); }
            if let Some(ref b) = body { req = req.json(b); }
            let resp = req.send().await.map_err(|e| format!("Network error: {}", e))?;
            let status = resp.status();
            if status.is_redirection() {
                return Err(format!("Unexpected redirect HTTP {}; redirects are disabled", status.as_u16()));
            }
            let retry_after = resp.headers()
                .get("retry-after")
                .and_then(|v| v.to_str().ok())
                .and_then(|s| s.parse::<u64>().ok());
            let raw = resp.text().await.unwrap_or_default();
            if status.is_success() {
                if raw.trim().is_empty() { return Ok(json!({})); }
                return serde_json::from_str(&raw).map_err(|_| "Malformed JSON response from server".to_string());
            }
            if can_retry && (status.as_u16() == 429 || status.is_server_error()) && i + 1 < attempts {
                let delay_ms = retry_after.map(|s| (s * 200).min(5000)).unwrap_or((200u64 << i).min(5000));
                tokio::time::sleep(Duration::from_millis(delay_ms)).await;
                continue;
            }
            let data: Value = serde_json::from_str(&raw).unwrap_or_else(|_| json!({}));
            let msg = data.get("message").and_then(|m| m.as_str()).unwrap_or("API error");
            return Err(format!("HTTP {}: {}", status.as_u16(), msg));
        }
        Err("Request failed".into())
    }

    pub async fn health(&self) -> Result<Value, String> { self.request(Method::GET, "/health", None, false).await }
    pub async fn get_types(&self) -> Result<Value, String> { self.request(Method::GET, "/api/types", None, false).await }
    pub async fn get_languages(&self) -> Result<Value, String> { self.request(Method::GET, "/api/languages", None, false).await }
    pub async fn send_broadcast(&self, payload: Value) -> Result<Value, String> { self.request(Method::POST, "/api/broadcast", Some(payload), true).await }
    pub async fn list_bots(&self) -> Result<Value, String> { self.request(Method::GET, "/api/bots", None, true).await }
    pub async fn get_status(&self, bot_id: &str) -> Result<Value, String> { self.request(Method::GET, &format!("/api/status/{}", encode_segment(bot_id)), None, true).await }
    pub async fn stop(&self, bot_id: &str) -> Result<Value, String> { self.request(Method::POST, "/api/stop", Some(json!({"bot_id": bot_id})), true).await }
    pub async fn list_campaigns(&self) -> Result<Value, String> { self.request(Method::GET, "/api/campaigns", None, true).await }
    pub async fn get_campaign(&self, id: &str) -> Result<Value, String> { self.request(Method::GET, &format!("/api/campaigns/{}", encode_segment(id)), None, true).await }
    pub async fn configure_cleanup(&self, enabled: bool, callback_url: &str, secret: &str) -> Result<Value, String> {
        self.request(Method::PUT, "/api/integrations/cleanup", Some(json!({"enabled": enabled, "callback_url": callback_url, "secret": secret})), true).await
    }
}

pub fn verify_webhook_secret(received: &str, expected: &str) -> bool {
    if received.is_empty() || expected.is_empty() { return false; }
    Sha256::digest(received.as_bytes()).ct_eq(&Sha256::digest(expected.as_bytes())).into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_validation_and_redaction() {
        assert!(BroadcastClient::new("", "https://broadcast.blackt.uk").is_err());
        assert!(BroadcastClient::new("bc_live_test_key", "http://remote.example").is_err());
        assert!(BroadcastClient::new("bc_live_test_key", "ftp://broadcast.blackt.uk").is_err());
        let c = BroadcastClient::new("bc_live_secret_xyz", "https://broadcast.blackt.uk").unwrap();
        let dbg = format!("{:?}", c);
        assert!(!dbg.contains("bc_live_secret_xyz"));
        assert!(dbg.contains("[REDACTED]"));
        assert!(verify_webhook_secret("whsec_abc", "whsec_abc"));
        assert!(!verify_webhook_secret("whsec_abc", "whsec_wrong"));
        assert!(!verify_webhook_secret("", "whsec_abc"));
    }
}
