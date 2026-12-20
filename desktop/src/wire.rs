use crate::http::{self, Route};
use reqwest::blocking::Client;
use std::{
    io::{self, Read},
    time::Duration,
};
use url::Url;

fn failed(_: reqwest::Error) -> io::Error {
    io::Error::other("请求失败，请检查代理认证及网络")
}
fn client(route: Option<Route<'_>>) -> io::Result<Client> {
    let mut b = Client::builder()
        .no_proxy()
        .redirect(reqwest::redirect::Policy::none())
        .timeout(Duration::from_secs(15))
        .user_agent("clash-verge/v2 Kazenlo/0.7.4");
    if let Some(r) = route {
        if !r.addr.ip().is_loopback() || r.addr.port() == 0 {
            return Err(io::Error::other("需要本机入口"));
        }
        let mut proxy = reqwest::Proxy::all(format!("http://{}", r.addr)).map_err(failed)?;
        if let Some(w) = r.credential {
            let key = w.upgrade().ok_or_else(|| io::Error::other("认证已失效"))?;
            let (u, p) = key
                .split_once(':')
                .ok_or_else(|| io::Error::other("无效凭据"))?;
            proxy = proxy.basic_auth(u, p);
        }
        b = b.proxy(proxy);
    }
    b.build().map_err(failed)
}
pub fn probe(
    url: &str,
    r: Route<'_>,
    limit: usize,
    mut progress: Option<&mut dyn FnMut(usize) -> bool>,
) -> io::Result<http::Response> {
    if r.credential.is_none() {
        return http::probe(url, r, limit, progress);
    }
    let client = client(Some(r))?;
    let mut u = Url::parse(url).map_err(io::Error::other)?;
    for _ in 0..4 {
        let mut res = client.get(u.clone()).send().map_err(failed)?;
        let code = res.status().as_u16() as u32;
        if res.status().is_redirection()
            && let Some(next) = res
                .headers()
                .get("location")
                .and_then(|h| h.to_str().ok())
                .and_then(|s| u.join(s).ok())
            && next.origin() == u.origin()
            && next.scheme() == "https"
            && next.username().is_empty()
            && next.password().is_none()
        {
            u = next;
            continue;
        }
        let mut body = Vec::new();
        let mut buf = [0; 16384];
        let mut total = 0usize;
        if limit > 0 && code == 200 {
            loop {
                let n = res.read(&mut buf)?;
                if n == 0 {
                    break;
                }
                total += n;
                if total > limit {
                    return Err(io::Error::other("响应超出限制"));
                }
                if let Some(cb) = progress.as_mut() {
                    if !cb(n) {
                        break;
                    }
                } else {
                    body.extend_from_slice(&buf[..n]);
                }
            }
        }
        if progress.is_some() {
            body = total.to_le_bytes().to_vec();
        }
        return Ok(http::Response {
            code,
            location: None,
            body,
        });
    }
    Err(io::Error::other("重定向过多"))
}
pub fn subscription(
    mut url: Url,
    r: Option<Route<'_>>,
    limit: usize,
) -> Result<(String, String), String> {
    // A literal loopback subscription belongs to this machine, even when
    // the active group rejects all traffic. Never send it to a remote node.
    let local = match url.host() {
        Some(url::Host::Ipv4(a)) => a.is_loopback(),
        Some(url::Host::Ipv6(a)) => a.to_canonical().is_loopback(),
        Some(url::Host::Domain(d)) => d.eq_ignore_ascii_case("localhost"),
        _ => false,
    };
    let client = client(if local { None } else { r }).map_err(|e| e.to_string())?;
    for _ in 0..5 {
        let res = client
            .get(url.clone())
            .send()
            .map_err(|_| "拉取失败，请检查代理认证或网络")?;
        if res.status().is_redirection() {
            let next = res
                .headers()
                .get("location")
                .and_then(|h| h.to_str().ok())
                .and_then(|s| url.join(s).ok())
                .ok_or("无效订阅跳转")?;
            if (local && next.origin() != url.origin())
                || next.scheme() != "https"
                || !next.username().is_empty()
                || next.password().is_some()
            {
                return Err("已拒绝不安全的订阅跳转".into());
            }
            url = next;
            continue;
        }
        if res.status() != 200 {
            return Err(format!("订阅更新失败 · HTTP {}", res.status().as_u16()));
        }
        let mut note = String::new();
        if let Some(v) = res
            .headers()
            .get("subscription-userinfo")
            .and_then(|h| h.to_str().ok())
        {
            let get = |name: &str| {
                v.split(';')
                    .filter_map(|s| s.trim().split_once('='))
                    .find(|(k, _)| *k == name)
                    .and_then(|(_, v)| v.parse::<u64>().ok())
            };
            if let (Some(up), Some(down), Some(total)) =
                (get("upload"), get("download"), get("total"))
                && total > 0
            {
                note = format!(
                    " · 已用 {:.1} / {:.1} GiB",
                    up.saturating_add(down) as f64 / 1073741824.,
                    total as f64 / 1073741824.
                );
            }
        }
        let mut buf = String::new();
        res.take(limit as u64 + 1)
            .read_to_string(&mut buf)
            .map_err(|_| "订阅读取失败")?;
        if buf.len() > limit {
            return Err("订阅超出大小限制".into());
        }
        return Ok((buf, note));
    }
    Err("订阅跳转过多".into())
}

#[test]
fn utf8_real_mixed_and_subscription() {
    use std::{
        io::{BufRead, BufReader, Write},
        net::{TcpListener, TcpStream},
        process::{Command, Stdio},
        sync::Arc,
        time::Instant,
    };
    let Some(core) = std::env::var_os("KAZENLO_TEST_CORE") else {
        return;
    };
    let origin = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}/test", origin.local_addr().unwrap());
    let addr = TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap();
    let key = Arc::<str>::from(format!("本地:测试:{}:!", addr.port()));
    let weak = Arc::downgrade(&key);
    let route = Route {
        addr,
        credential: Some(&weak),
    };
    let path = crate::library::new_path(&std::env::temp_dir())
        .unwrap()
        .with_extension("yaml");
    std::fs::write(
        &path,
        format!(
            "mixed-port: {}\nauthentication:\n  - '{}'\nrules:\n  - MATCH,DIRECT\n",
            addr.port(),
            key
        ),
    )
    .unwrap();
    struct Guard(std::process::Child, std::path::PathBuf);
    impl Drop for Guard {
        fn drop(&mut self) {
            let _ = self.0.kill();
            let _ = self.0.wait();
            let _ = std::fs::remove_file(&self.1);
        }
    }
    let mut child = Guard(
        Command::new(core)
            .arg("-f")
            .arg(&path)
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap(),
        path,
    );
    let begin = Instant::now();
    while TcpStream::connect(addr).is_err() {
        assert!(begin.elapsed() < Duration::from_secs(6) && child.0.try_wait().unwrap().is_none());
        std::thread::sleep(Duration::from_millis(40));
    }
    let worker = std::thread::spawn(move || {
        for _ in 0..2 {
            let (mut c, _) = origin.accept().unwrap();
            c.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
            for line in BufReader::new(&c).lines() {
                let line = line.unwrap();
                if line.is_empty() {
                    break;
                }
                assert!(!line.to_ascii_lowercase().contains("authorization:"));
            }
            c.write_all(b"HTTP/1.1 200 OK\r\nsubscription-userinfo: upload=1; download=2; total=1073741824\r\nContent-Length: 4\r\nConnection: close\r\n\r\nPASS").unwrap();
        }
    });
    let wrong = Arc::<str>::from("wrong:wrong");
    assert_eq!(
        probe(
            &url,
            Route {
                addr,
                credential: Some(&Arc::downgrade(&wrong))
            },
            8,
            None
        )
        .unwrap()
        .code,
        407
    );
    assert_eq!(probe(&url, route, 8, None).unwrap().ok().unwrap(), b"PASS");
    let (body, note) = subscription(Url::parse(&url).unwrap(), Some(route), 8).unwrap();
    assert_eq!(body, "PASS");
    assert!(note.contains("1.0 GiB"));
    worker.join().unwrap();
    drop(key);
    assert!(probe(&url, route, 8, None).is_err());
}
