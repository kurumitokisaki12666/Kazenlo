use crate::http::{self, Route};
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
fn json(url: &str, p: Route<'_>) -> Option<Value> {
    let r = crate::wire::probe(url, p, 262144, None).ok()?.ok().ok()?;
    serde_json::from_slice(&r).ok()
}
fn ping(name: &str, url: &str, p: Route<'_>) -> (String, String) {
    let begin = Instant::now();
    let status = match crate::wire::probe(url, p, 0, None) {
        Ok(v) if v.code == 407 => "代理认证失败".into(),
        Ok(v) => format!("HTTP {} · {} ms", v.code, begin.elapsed().as_millis()),
        Err(_) => "连接失败或超时".into(),
    };
    (name.into(), status)
}
pub fn query(cmd: &str, port: Route<'_>, mask: bool) -> Rows {
    let unavailable = || vec![("未获取到结果".into(), "请检查节点或服务".into())];
    if cmd == "risk" {
        return match crate::wire::probe("https://my.ippure.com/v1/info", port, 32768, None) {
            Ok(r) if r.code == 200 => risk_rows(&r.body, mask).unwrap_or_else(|| {
                vec![(
                    "IPPure 数据不完整".into(),
                    "请稍后重试或查看完整网页".into(),
                )]
            }),
            Ok(r) if r.code == 407 => vec![("本机代理认证失败".into(), "请检查入口账号".into())],
            Ok(r) => vec![("IPPure 暂不可用".into(), format!("HTTP {}", r.code))],
            Err(_) => vec![("无法连接 IPPure".into(), "请检查检测路径或稍后重试".into())],
        };
    }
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
        let sys = Route {
            addr: ([127, 0, 0, 1], 0).into(),
            credential: None,
        };
        if port.addr.port() == 0 {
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
            Route {
                addr: ([127, 0, 0, 1], port).into(),
                credential: None
            }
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
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::Duration,
};

pub fn speed(
    site: (&str, &str),
    endpoint: Route<'_>,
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
                let cb = |n: usize| {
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
                let _ = crate::wire::download(site.1, endpoint, cb, || {
                    cancel.load(Ordering::Acquire)
                        || start.elapsed() >= Duration::from_secs(10)
                        || bytes.load(Ordering::Relaxed) >= LIMIT
                });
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
fn geo(endpoint: Route<'_>, mask: bool, label: &str) -> Rows {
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
                        if mask {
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
        // A slow worker can still be connecting on the first progress tick.
        // Cancel only after four requests arrive, and bound fixture failures.
        let received = Arc::new(AtomicU64::new(0));
        let requests = received.clone();
        l.set_nonblocking(true).unwrap();
        let server = std::thread::spawn(move || {
            let deadline = Instant::now() + Duration::from_secs(10);
            std::thread::scope(|scope| {
                for _ in 0..4 {
                    let mut c = loop {
                        match l.accept() {
                            Ok((socket, _)) => break socket,
                            Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                                assert!(Instant::now() < deadline, "missing speed request");
                                std::thread::sleep(Duration::from_millis(5));
                            }
                            Err(e) => panic!("{e}"),
                        }
                    };
                    let requests = requests.clone();
                    scope.spawn(move || {
                        c.set_nonblocking(false).unwrap();
                        c.set_read_timeout(Some(Duration::from_secs(5))).unwrap();
                        c.set_write_timeout(Some(Duration::from_secs(5))).unwrap();
                        let mut buf = [0;1024];
                        assert!(c.read(&mut buf).unwrap()>0);
                        c.write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 1048576\r\nConnection: close\r\n\r\n").unwrap();
                        requests.fetch_add(1, Ordering::Release);
                        for _ in 0..64 {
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
            Route {
                addr,
                credential: None,
            },
            cancel.clone(),
            |_| {
                ticks += 1;
                if stop && received.load(Ordering::Acquire) == 4 {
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

fn risk_rows(bytes: &[u8], mask: bool) -> Option<Rows> {
    let v: Value = serde_json::from_slice(bytes).ok()?;
    let ip = v["ip"].as_str()?.parse::<std::net::IpAddr>().ok()?;
    let score = v["fraudScore"]
        .as_f64()
        .filter(|s| (0.0..=100.0).contains(s))?;
    let field = |key: &str| {
        v[key]
            .as_str()
            .filter(|x| !x.is_empty() && !x.contains(char::is_control))
            .unwrap_or("未知")
            .chars()
            .take(50)
            .collect::<String>()
    };
    let flag = |key: &str| match v[key].as_bool() {
        Some(true) => "是",
        Some(false) => "否",
        None => "未知",
    };
    let mut rows = vec![
        ("IPPure 风险分 · 越低越好".into(), format!("{score} / 100")),
        ("住宅 IP".into(), flag("isResidential").into()),
        ("广播 IP".into(), flag("isBroadcast").into()),
        (
            "出口 IP".into(),
            if mask {
                "••••••".into()
            } else {
                ip.to_string()
            },
        ),
    ];
    if !mask {
        rows.push(("国家或地区".into(), field("country")));
        if let Some(asn) = v["asn"].as_u64() {
            rows.push((format!("AS{asn}"), field("asOrganization")));
        }
    }
    Some(rows)
}
#[test]
fn risk_validates_and_masks() {
    let b=br#"{"ip":"2001:db8::1","fraudScore":0,"isResidential":false,"asn":64512,"asOrganization":"testnet"}"#;
    let x = risk_rows(b, true).unwrap();
    assert_eq!(x[0].1, "0 / 100");
    assert_eq!(x[1].1, "否");
    assert_eq!(x[2].1, "未知");
    assert!(!format!("{x:?}").contains("db8"));
    assert_eq!(x.len(), 4);
    assert_eq!(risk_rows(b, false).unwrap()[3].1, "2001:db8::1");
    for input in [
        r#"{"ip":"::1"}"#,
        r#"{"ip":"::1","fraudScore":101}"#,
        r#"{"ip":"bad","fraudScore":0}"#,
    ] {
        assert!(risk_rows(input.as_bytes(), false).is_none());
    }
}

#[test]
fn authenticated_diagnostics_no_origin_credentials() {
    use std::io::{BufRead, BufReader, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let key = Arc::<str>::from("demo:a:b");
    let weak = Arc::downgrade(&key);
    let route = Route {
        addr: listener.local_addr().unwrap(),
        credential: Some(&weak),
    };
    let worker = std::thread::spawn(move || {
        listener.set_nonblocking(true).unwrap();
        let start = Instant::now();
        let mut requests = 0;
        while requests < 19 && start.elapsed() < Duration::from_secs(15) {
            let Ok((mut c, _)) = listener.accept() else {
                std::thread::sleep(Duration::from_millis(10));
                continue;
            };
            c.set_nonblocking(false).unwrap();
            c.set_read_timeout(Some(Duration::from_secs(3))).unwrap();
            let mut ok = false;
            let mut tunnel = false;
            for line in BufReader::new(&c).lines() {
                let line = line.unwrap();
                if line.is_empty() {
                    break;
                }
                assert!(!line.to_ascii_lowercase().starts_with("authorization:"));
                tunnel |= line.starts_with("CONNECT ");
                ok |= line.eq_ignore_ascii_case("Proxy-Authorization: Basic ZGVtbzphOmI=");
            }
            assert!(ok);
            if tunnel {
                c.write_all(
                    b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                )
                .unwrap();
            } else {
                c.write_all(
                    b"HTTP/1.1 200 OK\r\nContent-Length: 4\r\nConnection: close\r\n\r\ntest",
                )
                .unwrap();
            }
            requests += 1;
        }
        requests
    });
    assert_eq!(query("matrix", route, true).len(), 10);
    query("dns:example.invalid", route, true);
    geo(route, true, "local");
    query("risk", route, true);
    let rows = speed(
        ("test", "http://probe.invalid/"),
        route,
        Arc::new(AtomicBool::new(false)),
        |_| {},
    );
    assert_eq!(worker.join().unwrap(), 19);
    assert!(
        rows[0].1.ends_with(" · 16 B"),
        "four authenticated readers must each receive four bytes"
    );
}

#[test]
fn cancel_stalled_body() {
    use std::io::{Read, Write};
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = listener.local_addr().unwrap();
    let cancel = Arc::new(AtomicBool::new(false));
    let signal = cancel.clone();
    let server = std::thread::spawn(move || {
        let (mut stream, _) = listener.accept().unwrap();
        assert!(stream.read(&mut [0; 1024]).unwrap() > 0);
        stream
            .write_all(b"HTTP/1.1 200 OK\r\nContent-Length: 80000\r\n\r\nx")
            .unwrap();
        std::thread::sleep(Duration::from_millis(120));
        signal.store(true, Ordering::Release);
        let at = Instant::now();
        std::thread::sleep(Duration::from_secs(2));
        drop(stream);
        at
    });
    let rows = speed(
        ("test", "http://speed.invalid/"),
        Route {
            addr,
            credential: None,
        },
        cancel,
        |_| {},
    );
    let end = Instant::now();
    assert_eq!(rows[0].1, "已取消");
    assert!(end.duration_since(server.join().unwrap()) < Duration::from_secs(1));
}
