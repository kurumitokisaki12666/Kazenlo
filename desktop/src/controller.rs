use serde_json::{Value as Json, json};
use std::{
    io::{Read, Write},
    net::{SocketAddr, TcpStream},
    time::Duration,
};

#[derive(Clone)]
pub struct Controller {
    pub address: SocketAddr,
    pub token: String,
}
pub type Result<T> = std::result::Result<T, String>;

impl Controller {
    pub fn get(&self, path: &str) -> Result<Json> {
        self.call("GET", path, Json::Null)
    }
    pub fn call(&self, method: &str, path: &str, body: Json) -> Result<Json> {
        let mut conn = TcpStream::connect_timeout(&self.address, Duration::from_millis(500))
            .map_err(|_| "无法连接本机内核")?;
        self.request(&mut conn, method, path, body, false)
    }
    pub fn poll(&self, slot: &mut Option<TcpStream>) -> Result<Json> {
        let mut conn = match slot.take() {
            Some(c) => c,
            None => TcpStream::connect_timeout(&self.address, Duration::from_millis(500))
                .map_err(|_| "无法连接本机内核")?,
        };
        let v = self.request(&mut conn, "GET", "/connections", Json::Null, true)?;
        *slot = Some(conn);
        Ok(v)
    }
    fn request(
        &self,
        c: &mut TcpStream,
        method: &str,
        path: &str,
        body: Json,
        keep: bool,
    ) -> Result<Json> {
        let timeout = if path == "/tun/windows" {
            60
        } else if path.starts_with("/configs?") {
            40
        } else if path.contains("/delay?") {
            17
        } else {
            3
        };
        c.set_read_timeout(Some(Duration::from_secs(timeout)))
            .map_err(|_| "无法设置超时")?;
        c.set_write_timeout(Some(Duration::from_secs(2)))
            .map_err(|_| "无法设置超时")?;
        let content = if body.is_null() {
            String::new()
        } else {
            body.to_string()
        };
        let connection = if keep { "keep-alive" } else { "close" };
        write!(c,"{method} {path} HTTP/1.1\r\nHost: {}\r\nAuthorization: Bearer {}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: {connection}\r\nX-Kazenlo-Poll: 1\r\n\r\n{content}",self.address,self.token,content.len()).map_err(|_|"发送内核请求失败")?;
        let mut bytes = Vec::with_capacity(4096);
        let mut buf = [0; 8192];
        let mut header = None;
        loop {
            let n = c.read(&mut buf).map_err(|_| "内核响应超时")?;
            if n == 0 {
                return Err("内核连接已关闭".into());
            }
            bytes.extend_from_slice(&buf[..n]);
            if header.is_none() {
                if let Some(end) = bytes.windows(4).position(|s| s == b"\r\n\r\n") {
                    let head = std::str::from_utf8(&bytes[..end]).map_err(|_| "无效响应")?;
                    let code = head.split_whitespace().nth(1).unwrap_or("");
                    let probe_error =
                        code == "504" && path.starts_with("/proxies/") && path.contains("/delay?");
                    if !code.starts_with('2') && !probe_error {
                        return Err(match code {
                            "401" => "控制接口鉴权失败",
                            "409" => {
                                "当前入口、认证或 TUN 配置不兼容。请先停止再应用，原配置仍保留。"
                            }
                            "403" => "操作被内核拒绝",
                            "504" => "请求超时",
                            _ if path == "/tun/windows" => {
                                "TUN 切换失败，请检查管理员权限、网卡冲突及路由配置"
                            }
                            _ => "内核拒绝了请求",
                        }
                        .into());
                    }
                    let size = head
                        .lines()
                        .filter_map(|s| s.split_once(':'))
                        .find(|(k, _)| k.eq_ignore_ascii_case("content-length"))
                        .and_then(|(_, v)| v.trim().parse::<usize>().ok())
                        .filter(|v| *v <= 16 * 1024 * 1024)
                        .ok_or("内核响应长度异常")?;
                    header = Some((end + 4, size, probe_error));
                } else if bytes.len() > 16384 {
                    return Err("响应头过长".into());
                }
            }
            if let Some((offset, len, probe_error)) = header
                && bytes.len() >= offset + len
            {
                if probe_error {
                    let detail = serde_json::from_slice::<Json>(&bytes[offset..offset + len])
                        .unwrap_or_default();
                    return Err(
                        probe_failure(detail["message"].as_str().unwrap_or_default()).into(),
                    );
                }
                return if len == 0 {
                    Ok(Json::Null)
                } else {
                    serde_json::from_slice(&bytes[offset..offset + len])
                        .map_err(|_| "内核数据异常".into())
                };
            }
        }
    }
    pub fn select(&self, group: &str, member: &str) -> Result<()> {
        self.call(
            "PUT",
            &format!("/proxies/{}", encode(group)),
            json!({"name":member}),
        )?;
        Ok(())
    }
    pub fn delay(&self, name: &str, url: &str, timeout: u32) -> Result<u64> {
        let path = format!(
            "/proxies/{}/delay?url={}&timeout={timeout}",
            encode(name),
            encode(url)
        );
        self.get(&path)?["delay"]
            .as_u64()
            .map(|n| n.max(1))
            .ok_or("无响应".into())
    }
}
fn probe_failure(message: &str) -> &'static str {
    let m = message.to_ascii_lowercase();
    for (tag, words) in [
        ("超时", &["timeout", "timed out", "deadline"][..]),
        (
            "认证失败",
            &["auth", "password", "unauthorized", "credentials"],
        ),
        ("握手失败", &["tls", "certificate", "handshake"]),
        ("连接拒绝", &["refused", "10061"]),
        ("解析失败", &["resolve", "dns", "lookup"]),
        ("状态异常", &["status", "non-http"]),
        ("未支持", &["unsupported", "not supported"]),
    ] {
        if words.iter().any(|word| m.contains(word)) {
            return tag;
        }
    }
    "测速失败"
}
#[test]
fn safe_probe_errors() {
    assert_eq!(
        probe_failure("TLS handshake: certificate rejected"),
        "握手失败"
    );
    assert_eq!(probe_failure("connect timed out"), "超时");
    assert_eq!(probe_failure("authentication failed"), "认证失败");
    assert_eq!(probe_failure("non-http response"), "状态异常");
    assert_eq!(probe_failure("unknown detail"), "测速失败");
}
fn encode(value: &str) -> String {
    url::form_urlencoded::byte_serialize(value.as_bytes())
        .collect::<String>()
        .replace('+', "%20")
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn encoded_paths() {
        assert_eq!(encode("香 港/a+b"), "%E9%A6%99%20%E6%B8%AF%2Fa%2Bb");
    }
    #[test]
    fn fragmented_keep_alive() {
        let socket = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let ctl = Controller {
            address: socket.local_addr().unwrap(),
            token: "local-test".into(),
        };
        let worker = std::thread::spawn(move || {
            let (mut c, _) = socket.accept().unwrap();
            for _ in 0..2 {
                let mut r = Vec::new();
                while !r.ends_with(b"\r\n\r\n") {
                    let mut b = [0];
                    c.read_exact(&mut b).unwrap();
                    r.push(b[0]);
                }
                assert!(
                    String::from_utf8(r)
                        .unwrap()
                        .contains("Authorization: Bearer local-test")
                );
                for bytes in [
                    b"HTTP/1.1 200 OK\r\nContent-Le".as_slice(),
                    b"ngth: 2\r\n\r\n{",
                    b"}",
                ] {
                    c.write_all(bytes).unwrap();
                }
            }
        });
        let mut stream = None;
        for _ in 0..2 {
            assert_eq!(ctl.poll(&mut stream).unwrap(), json!({}));
        }
        worker.join().unwrap();
    }
}
