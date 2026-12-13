use serde::Deserialize;
use serde_json::{Value, json};
use std::fs;
use std::path::Path;

#[derive(Deserialize)]
struct DiagRequest {
    config_text: String,
    logs: Vec<String>,
    output_path: Option<String>,
    version: Option<String>,
}

const SENSITIVE_KEYS: &[&str] = &[
    "password:",
    "uuid:",
    "secret:",
    "private-key:",
    "public-key:",
    "short-id:",
    "token:",
    "auth:",
    "obfs-password:",
    "preshared-key:",
    "authorization:",
];

pub fn sanitize_line(line: &str) -> String {
    let trimmed_lower = line.trim_start().to_ascii_lowercase();
    for key in SENSITIVE_KEYS {
        if let Some(pos) = trimmed_lower.find(key) {
            let leading = line.len() - line.trim_start().len();
            let prefix_end = leading + pos + key.len();
            if prefix_end <= line.len() {
                return format!("{} <REDACTED>", &line[..prefix_end]);
            }
        }
    }
    // Redact any external URLs (preserving localhost / standard public 204 test endpoints)
    if trimmed_lower.contains("http://") || trimmed_lower.contains("https://") {
        let is_safe_public = trimmed_lower.contains("127.0.0.1")
            || trimmed_lower.contains("localhost")
            || trimmed_lower.contains("gstatic.com/generate_204")
            || trimmed_lower.contains("cp.cloudflare.com");
        if !is_safe_public {
            return redact_urls(line);
        }
    }
    line.to_owned()
}

fn redact_urls(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(idx) = rest.find("http://").or_else(|| rest.find("https://")) {
        out.push_str(&rest[..idx]);
        let after = &rest[idx..];
        let end = after
            .find(|c: char| c.is_whitespace() || matches!(c, '"' | '\'' | ')' | ']' | ','))
            .unwrap_or(after.len());
        let url_part = &after[..end];
        if let Some(scheme_end) = url_part.find("://") {
            out.push_str(&url_part[..scheme_end + 3]);
            out.push_str("<REDACTED_URL>");
        } else {
            out.push_str("<REDACTED_URL>");
        }
        rest = &after[end..];
    }
    out.push_str(rest);
    out
}

pub fn build_report(version: &str, config_text: &str, logs: &[String]) -> String {
    let mut out = String::new();
    out.push_str("# Kazenlo Sanitized Diagnostic Report\n");
    out.push_str(&format!("version: {version}\n\n"));
    out.push_str("## Sanitized Config\n");
    for line in config_text.lines() {
        out.push_str(&sanitize_line(line));
        out.push('\n');
    }
    out.push_str("\n## Recent Logs\n");
    let start = logs.len().saturating_sub(200);
    for line in &logs[start..] {
        out.push_str(&sanitize_line(line));
        out.push('\n');
    }
    out
}

pub fn handle(raw: &str) -> Result<Value, String> {
    let req: DiagRequest = serde_json::from_str(raw).map_err(|e| e.to_string())?;
    let report = build_report(
        req.version.as_deref().unwrap_or("unknown"),
        &req.config_text,
        &req.logs,
    );
    if let Some(ref path) = req.output_path {
        let p = Path::new(path);
        if let Some(parent) = p.parent() {
            let _ = fs::create_dir_all(parent);
        }
        fs::write(p, report.as_bytes()).map_err(|e| format!("写入脱敏诊断报告失败：{e}"))?;
    }
    Ok(json!({
        "report": report,
        "bytes": report.len(),
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redacts_secrets_uuids_and_subscription_urls() {
        let cfg = r#"
secret: super-secret-key
proxies:
  - name: node1
    type: vless
    uuid: 12345678-1234-4123-8123-1234567890ab
    password: my-secret-password
    public-key: abcdef123456
"#;
        let logs = vec![
            "fetch https://sub.example.invalid/api/v1/subscribe?token=secret123 ok".to_owned(),
            "normal info line".to_owned(),
        ];
        let report = build_report("0.3.0", cfg, &logs);
        assert!(!report.contains("super-secret-key"));
        assert!(!report.contains("12345678-1234-4123-8123-1234567890ab"));
        assert!(!report.contains("my-secret-password"));
        assert!(!report.contains("abcdef123456"));
        assert!(!report.contains("secret123"));
        assert!(report.contains("<REDACTED>"));
        assert!(report.contains("<REDACTED_URL>"));
        assert!(report.contains("normal info line"));
    }
}
