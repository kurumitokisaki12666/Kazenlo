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
fn json(url: &str, p: SocketAddr) -> Option<Value> {
    let r = http::probe(url, p, 262144, None).ok()?.ok().ok()?;
    serde_json::from_slice(&r).ok()
}
fn ping(name: &str, url: &str, p: SocketAddr) -> (String, String) {
    let begin = Instant::now();
    let status = match http::probe(url, p, 0, None) {
        Ok(v) => format!("HTTP {} · {} ms", v.code, begin.elapsed().as_millis()),
        Err(_) => "连接失败或超时".into(),
    };
    (name.into(), status)
}
pub fn query(cmd: &str, port: SocketAddr, mask: bool) -> Rows {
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
    } else if cmd == "geo" {
        let sys = SocketAddr::from(([127, 0, 0, 1], 0));
        if port.port() == 0 {
            return geo(sys, mask, "系统网络");
        }
        std::thread::scope(|scope| {
            let other = scope.spawn(|| geo(sys, mask, "系统网络"));
            let mut result = geo(port, mask, "本机代理");
            result.extend(other.join().unwrap_or_default());
            result
        })
    } else if let Some(host) = cmd.strip_prefix("dns:") {
        let mut rows = vec![];
        for q in ["A", "AAAA"] {
            let start = Instant::now();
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
                            format!(
                                "{} · TTL {} s · {} ms",
                                q,
                                a["TTL"].as_u64().unwrap_or_default(),
                                start.elapsed().as_millis()
                            ),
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
        ping(
            "local",
            "http://probe.invalid/",
            ([127, 0, 0, 1], port).into()
        )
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

use std::{
    net::SocketAddr,
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::Duration,
};

pub fn speed(
    site: (&str, &str),
    endpoint: SocketAddr,
    cancel: Arc<AtomicBool>,
    mut notify: impl FnMut(Rows),
) -> Rows {
    const LIMIT: u64 = 100_000_000;
    let start = Instant::now();
    let bytes = AtomicU64::new(0);
    let first = AtomicU64::new(0);
    let completed = AtomicU64::new(0);
    let mut bars = std::collections::VecDeque::new();
    let mut peak = 0.0_f64;
    let mut previous = 0;
    let mut last = Instant::now();
    let mut result = vec![];
    std::thread::scope(|scope| {
        for _ in 0..4 {
            scope.spawn(|| {
                let mut cb = |n: usize| {
                    if cancel.load(Ordering::Acquire) || start.elapsed() >= Duration::from_secs(10)
                    {
                        return false;
                    }
                    let _ = first.compare_exchange(
                        0,
                        start.elapsed().as_micros() as u64 + 1,
                        Ordering::Relaxed,
                        Ordering::Relaxed,
                    );
                    bytes.fetch_add(n as u64, Ordering::Relaxed) + (n as u64) < LIMIT
                };
                let _ = http::probe(site.1, endpoint, 110_000_000, Some(&mut cb));
                completed.fetch_add(1, Ordering::Release);
            });
        }
        loop {
            std::thread::sleep(Duration::from_millis(250));
            let n = bytes.load(Ordering::Relaxed);
            let t = first.load(Ordering::Relaxed);
            let end = completed.load(Ordering::Acquire) == 4
                || cancel.load(Ordering::Acquire)
                || n >= LIMIT
                || start.elapsed() >= Duration::from_secs(10);
            let elapsed = start.elapsed().as_secs_f64();
            let avg = n as f64 * 8e-6 / (elapsed - t as f64 * 1e-6).max(0.001);
            let rate = (n - previous) as f64 * 8e-6 / last.elapsed().as_secs_f64();
            last = Instant::now();
            previous = n;
            peak = peak.max(rate).max(avg);
            if bars.len() == 24 {
                bars.pop_front();
            }
            bars.push_back(rate);
            let graph: String = bars
                .iter()
                .map(|v| {
                    ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█']
                        [((v / peak.max(0.01)) * 7.).round() as usize]
                })
                .collect();
            result = vec![
                (
                    site.0.into(),
                    format!("{elapsed:.1} s · {}", crate::traffic::human(n)),
                ),
                (
                    graph,
                    if end {
                        format!("平均 {avg:.2} Mbps")
                    } else {
                        format!("当前 {rate:.2} Mbps")
                    },
                ),
                (
                    if t == 0 {
                        "等待首字节".into()
                    } else {
                        format!("首字节 {} ms", t / 1000)
                    },
                    format!("峰值 {peak:.2} Mbps"),
                ),
            ];
            if end {
                break;
            }
            notify(result.clone());
        }
    });
    if cancel.load(Ordering::Acquire) {
        return vec![("带宽测速".into(), "已取消".into())];
    }
    if bytes.load(Ordering::Relaxed) == 0 {
        return vec![("未收到数据".into(), "请更换测速源".into())];
    }
    result
}
fn geo(endpoint: SocketAddr, mask: bool, label: &str) -> Rows {
    for url in ["https://ipwho.is/", "https://api.ip.sb/geoip"] {
        if let Some(v) = json(url, endpoint)
            && v["ip"]
                .as_str()
                .is_some_and(|ip| ip.parse::<std::net::IpAddr>().is_ok())
        {
            let mut rows = vec![];
            for (name, k) in [
                ("出口 IP", "ip"),
                ("国家/地区", "country"),
                ("城市", "city"),
                ("运营商", "isp"),
                ("组织", "organization"),
                ("ASN", "asn"),
            ] {
                let field = v.get(k).unwrap_or(&v["connection"][k]);
                if field.is_string() || field.is_number() {
                    let text = field
                        .as_str()
                        .map(str::to_owned)
                        .unwrap_or_else(|| field.to_string());
                    rows.push((
                        format!("{label} · {name}"),
                        if mask && k == "ip" {
                            "••••••".into()
                        } else {
                            text.chars().take(96).collect()
                        },
                    ));
                }
            }
            return rows;
        }
    }
    vec![(label.into(), "无法获取出口信息".into())]
}
#[test]
fn parallel_stream_and_cancel() {
    use std::io::{Read, Write};
    for stop in [false, true] {
        let l = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = l.local_addr().unwrap();
        let server = std::thread::spawn(move || {
            std::thread::scope(|scope| {
                for _ in 0..4 {
                    let (mut c, _) = l.accept().unwrap();
                    scope.spawn(move||{
                    let mut buf=[0;1024];
                    assert!(c.read(&mut buf).unwrap()>0);
                    c.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 1048576\r\nConnection: close\r\n\r\n").unwrap();
                    for _ in 0..64{
                        if c.write_all(&[1;16384]).is_err(){break}
                        std::thread::sleep(Duration::from_millis(10));
                    }
                });
                }
            });
        });
        let cancel = Arc::new(AtomicBool::new(false));
        let mut ticks = 0;
        let rows = speed(
            ("test", "http://speed.invalid/"),
            addr,
            cancel.clone(),
            |_| {
                ticks += 1;
                if stop {
                    cancel.store(true, Ordering::Release)
                }
            },
        );
        assert!(ticks > 0);
        if stop {
            assert_eq!(rows[0].1, "已取消")
        } else {
            assert!(rows[0].1.contains("4.00 MB"));
            assert!(rows[2].1.contains("峰值"))
        }
        server.join().unwrap();
    }
}
