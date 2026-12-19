use crate::http;
use serde_json::Value;
use std::time::Instant;
pub const SITES: [(&str, &str); 10] = [
    ("Google", "https://www.google.com/generate_204"),
    ("YouTube", "https://www.youtube.com/generate_204"),
    ("ChatGPT", "https://chatgpt.com/"),
    ("Gemini", "https://gemini.google.com/"),
    ("GitHub", "https://github.com/"),
    ("Telegram", "https://api.telegram.org/"),
    ("Netflix", "https://www.netflix.com/title/80018499"),
    ("Disney+", "https://www.disneyplus.com/"),
    ("哔哩哔哩", "https://api.bilibili.com/x/web-interface/nav"),
    ("Apple", "http://captive.apple.com/hotspot-detect.html"),
];
pub const BAND: [(&str, &str); 3] = [
    (
        "Cloudflare · 25 MB",
        "https://speed.cloudflare.com/__down?bytes=25000000",
    ),
    (
        "CacheFly · 50 MB",
        "https://cachefly.cachefly.net/50mb.test",
    ),
    (
        "Hetzner · 100 MB",
        "https://nbg1-speed.hetzner.com/100MB.bin",
    ),
];
type Rows = Vec<(String, String)>;
fn json(url: &str, p: u16) -> Option<Value> {
    let r = http::measure(url, p, 262144, false).ok()?.ok().ok()?;
    serde_json::from_slice(&r).ok()
}
fn ping(name: &str, url: &str, p: u16) -> (String, String) {
    let begin = Instant::now();
    let status = match http::measure(url, p, 0, false) {
        Ok(v) => format!("HTTP {} · {} ms", v.code, begin.elapsed().as_millis()),
        Err(_) => "连接失败或超时".into(),
    };
    (name.into(), status)
}
pub fn query(cmd: &str, port: u16, mask: bool) -> Rows {
    let unavailable = || vec![("未获取到结果".into(), "请检查节点或服务".into())];
    if cmd == "matrix" {
        let mut all = vec![];
        for chunk in SITES.chunks(5) {
            std::thread::scope(|scope| {
                let workers: Vec<_> = chunk
                    .iter()
                    .map(|&(name, url)| scope.spawn(move || ping(name, url, port)))
                    .collect();
                for task in workers {
                    if let Ok(row) = task.join() {
                        all.push(row)
                    }
                }
            });
        }
        all
    } else if cmd == "gemini" {
        std::thread::scope(|scope| {
            let sys = scope.spawn(|| {
                let start = Instant::now();
                match http::get(SITES[3].1, false, 0) {
                    Ok(v) => format!("HTTP {} · {} ms", v.code, start.elapsed().as_millis()),
                    Err(_) => "连接失败或超时".to_owned(),
                }
            });
            let local = ping("Gemini · 当前代理", SITES[3].1, port);
            vec![
                local,
                (
                    "Gemini · Windows 默认网络".into(),
                    sys.join().unwrap_or_default(),
                ),
            ]
        })
    } else if let Some(site) = cmd
        .strip_prefix("speed:")
        .and_then(|s| s.parse::<usize>().ok())
        .and_then(|i| BAND.get(i))
    {
        let start = Instant::now();
        if let Ok(r) = http::measure(site.1, port, 110_000_000, true)
            && r.code == 200
            && let Ok(b) = r.body.try_into()
        {
            let n = usize::from_le_bytes(b);
            if n >= 1_000_000 {
                return vec![
                    (
                        site.0.into(),
                        format!(
                            "{:.2} Mbps",
                            n as f64 * 8e-6 / start.elapsed().as_secs_f64()
                        ),
                    ),
                    ("实际接收".into(), crate::traffic::human(n as u64)),
                ];
            }
        }
        unavailable()
    } else if cmd == "geo" {
        for url in ["https://ipwho.is/", "https://api.ip.sb/geoip"] {
            if let Some(v) = json(url, port)
                && v["ip"]
                    .as_str()
                    .is_some_and(|ip| ip.parse::<std::net::IpAddr>().is_ok())
            {
                let mut rows = vec![];
                for (n, key) in [
                    ("出口 IP", "ip"),
                    ("国家/地区", "country"),
                    ("城市", "city"),
                    ("运营商", "isp"),
                    ("组织", "organization"),
                ] {
                    if let Some(value) = v[key].as_str().or_else(|| v["connection"][key].as_str()) {
                        rows.push((
                            n.into(),
                            if mask && key == "ip" {
                                "••••••".into()
                            } else {
                                value.chars().take(96).collect()
                            },
                        ));
                    }
                }
                return rows;
            }
        }
        unavailable()
    } else if let Some(host) = cmd.strip_prefix("dns:") {
        let mut rows = vec![];
        for q in ["A", "AAAA"] {
            if let Some(v) = json(
                &format!("https://dns.google/resolve?name={host}&type={q}"),
                port,
            ) {
                for a in v["Answer"].as_array().into_iter().flatten().take(12) {
                    if let Some(ip) = a["data"]
                        .as_str()
                        .filter(|s| s.parse::<std::net::IpAddr>().is_ok())
                    {
                        rows.push((
                            q.into(),
                            if mask {
                                "••••••".into()
                            } else {
                                ip.into()
                            },
                        ))
                    }
                }
            }
        }
        if rows.is_empty() { unavailable() } else { rows }
    } else {
        unavailable()
    }
}
#[test]
fn loopback_only() {
    use std::io::{Read, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    let t = std::thread::spawn(move || {
        for _ in 0..2 {
            let (mut s, _) = listener.accept().unwrap();
            let mut data = [0; 2048];
            let n = s.read(&mut data).unwrap();
            assert!(data[..n].starts_with(b"GET http://probe.invalid/"));
            s.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 5\r\nConnection: close\r\n\r\nhello")
                .unwrap();
        }
    });
    assert!(
        ping("local", "http://probe.invalid/", port)
            .1
            .contains("200")
    );
    assert_eq!(
        http::measure("http://probe.invalid/", port, 10, true)
            .unwrap()
            .body,
        5usize.to_le_bytes()
    );
    t.join().unwrap();
}
