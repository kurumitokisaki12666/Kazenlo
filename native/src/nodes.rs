use base64::Engine;
use base64::engine::general_purpose::{STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD};
use serde::Deserialize;
use serde_json::{Value as JsonValue, json};
use serde_yaml::{Mapping, Value as YamlValue};
use std::collections::{HashMap, HashSet};
use url::Url;

#[derive(Deserialize)]
struct ImportRequest {
    raw: String,
    existing_yaml: Option<String>,
}

#[cfg(windows)]
#[derive(Deserialize)]
struct FetchSubRequest {
    url: String,
    existing_yaml: Option<String>,
}

pub fn import_nodes(input: &str) -> Result<JsonValue, String> {
    let req: ImportRequest = serde_json::from_str(input).map_err(|e| e.to_string())?;
    process_import(&req.raw, req.existing_yaml.as_deref())
}

#[cfg(windows)]
pub fn fetch_subscription(input: &str) -> Result<JsonValue, String> {
    let req: FetchSubRequest = serde_json::from_str(input).map_err(|e| e.to_string())?;
    let body = crate::http::fetch_subscription(&req.url, 8 * 1024 * 1024)
        .and_then(crate::http::Response::ok)
        .map_err(|e| format!("拉取订阅失败：{e}"))?;
    let text = String::from_utf8(body).map_err(|_| "订阅内容不是有效的 UTF-8 文本。".to_owned())?;
    process_import(&text, req.existing_yaml.as_deref())
}

fn process_import(raw: &str, existing_yaml: Option<&str>) -> Result<JsonValue, String> {
    let trimmed = raw.trim_start_matches('\u{feff}').trim();
    if trimmed.is_empty() {
        return Err("输入内容为空。".into());
    }

    // 1. If the input is already a full Mihomo/Clash YAML profile, preserve original text safely
    // (avoids breaking airport YAML anchors/comments/merge keys during round-trip serialization)
    if looks_like_mihomo_yaml(trimmed) {
        let yaml_out = ensure_yaml_text_headers(trimmed);
        let proxy_count = count_yaml_proxies(&yaml_out);
        return Ok(json!({
            "yaml": yaml_out,
            "added": proxy_count,
            "mode": "full_yaml",
            "warnings": [],
        }));
    }

    // 2. Otherwise try decoding as Base64 subscription (multi-line share URIs) or direct share URIs
    let lines_text = if !trimmed.contains("://") {
        decode_base64_str(trimmed).unwrap_or_else(|| trimmed.to_owned())
    } else {
        trimmed.to_owned()
    };

    // Check again in case Base64 decoded into a Mihomo YAML
    let decoded_trimmed = lines_text.trim_start_matches('\u{feff}').trim();
    if looks_like_mihomo_yaml(decoded_trimmed) {
        let yaml_out = ensure_yaml_text_headers(decoded_trimmed);
        let proxy_count = count_yaml_proxies(&yaml_out);
        return Ok(json!({
            "yaml": yaml_out,
            "added": proxy_count,
            "mode": "full_yaml",
            "warnings": [],
        }));
    }

    let mut parsed_nodes = Vec::new();
    let mut warnings = Vec::new();
    for (idx, line) in lines_text.lines().enumerate() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        match parse_share_uri(line, idx + 1) {
            Ok(node) => parsed_nodes.push(node),
            Err(err) => warnings.push(format!("第 {} 行跳过：{err}", idx + 1)),
        }
    }

    if parsed_nodes.is_empty() {
        return Err(if warnings.is_empty() {
            "未识别到任何支持的节点链接或 Mihomo YAML 配置。".into()
        } else {
            warnings.join("\n")
        });
    }

    let (yaml_out, added) = merge_nodes_into_yaml(existing_yaml, parsed_nodes)?;
    Ok(json!({
        "yaml": yaml_out,
        "added": added,
        "mode": "nodes",
        "warnings": warnings,
    }))
}

fn looks_like_mihomo_yaml(text: &str) -> bool {
    text.lines().any(|l| {
        let t = l.trim();
        t.starts_with("proxies:")
            || t.starts_with("proxy-groups:")
            || t.starts_with("mixed-port:")
            || t.starts_with("rules:")
    })
}

fn ensure_yaml_text_headers(text: &str) -> String {
    let has_port = text.lines().any(|l| {
        let t = l.trim_start();
        t.starts_with("mixed-port:") || t.starts_with("port:") || t.starts_with("socks-port:")
    });
    let has_ctrl = text.lines().any(|l| {
        let t = l.trim_start();
        t.starts_with("external-controller:")
            && t.split_once(':')
                .map(|(_, v)| !v.trim().trim_matches('"').trim_matches('\'').is_empty())
                .unwrap_or(false)
    });
    let mut prefix = String::new();
    if !has_port {
        prefix.push_str("mixed-port: 7890\n");
    }
    if !has_ctrl {
        prefix.push_str("external-controller: 127.0.0.1:9090\n");
    }
    if prefix.is_empty() {
        text.to_owned()
    } else {
        format!("{prefix}{text}")
    }
}

fn count_yaml_proxies(text: &str) -> usize {
    if let Ok(doc) = serde_yaml::from_str::<YamlValue>(text)
        && let Some(seq) = doc.get("proxies").and_then(YamlValue::as_sequence)
    {
        return seq.len();
    }
    // Fallback heuristic if YAML has non-standard merge keys
    text.lines()
        .filter(|l| l.trim_start().starts_with("- {name:") || l.trim_start().starts_with("- name:"))
        .count()
}

fn ensure_controller_and_port(doc: &mut YamlValue) {
    let Some(map) = doc.as_mapping_mut() else {
        return;
    };
    let has_port = map.contains_key(YamlValue::String("mixed-port".into()))
        || map.contains_key(YamlValue::String("port".into()))
        || map.contains_key(YamlValue::String("socks-port".into()));
    if !has_port {
        map.insert(
            YamlValue::String("mixed-port".into()),
            YamlValue::Number(7890.into()),
        );
    }
    let has_ctrl = map
        .get(YamlValue::String("external-controller".into()))
        .and_then(YamlValue::as_str)
        .is_some_and(|s| !s.trim().is_empty());
    if !has_ctrl {
        map.insert(
            YamlValue::String("external-controller".into()),
            YamlValue::String("127.0.0.1:9090".into()),
        );
    }
}

fn merge_nodes_into_yaml(
    existing_yaml: Option<&str>,
    new_nodes: Vec<Mapping>,
) -> Result<(String, usize), String> {
    let mut doc: YamlValue = existing_yaml
        .filter(|s| looks_like_mihomo_yaml(s))
        .and_then(|s| serde_yaml::from_str(s).ok())
        .unwrap_or_else(default_mihomo_skeleton);

    ensure_controller_and_port(&mut doc);
    let map = doc
        .as_mapping_mut()
        .ok_or_else(|| "配置根节点必须是 YAML 映射。".to_owned())?;

    let proxies_key = YamlValue::String("proxies".into());
    if !map.contains_key(&proxies_key) || !map[&proxies_key].is_sequence() {
        map.insert(proxies_key.clone(), YamlValue::Sequence(Vec::new()));
    }

    let mut existing_names: HashSet<String> = map[&proxies_key]
        .as_sequence()
        .unwrap()
        .iter()
        .filter_map(|v| v.get("name").and_then(YamlValue::as_str).map(str::to_owned))
        .collect();

    let mut added_names = Vec::new();
    let seq = map.get_mut(&proxies_key).unwrap().as_sequence_mut().unwrap();
    for mut node in new_nodes {
        let base_name = node
            .get(YamlValue::String("name".into()))
            .and_then(YamlValue::as_str)
            .unwrap_or("Node")
            .to_owned();
        let mut unique = base_name.clone();
        let mut suffix = 2usize;
        while existing_names.contains(&unique) {
            unique = format!("{base_name} #{suffix}");
            suffix += 1;
        }
        existing_names.insert(unique.clone());
        node.insert(YamlValue::String("name".into()), YamlValue::String(unique.clone()));
        seq.push(YamlValue::Mapping(node));
        added_names.push(unique);
    }

    // Append newly imported nodes to Proxy / Auto groups (or create them if missing)
    let groups_key = YamlValue::String("proxy-groups".into());
    if !map.contains_key(&groups_key) || !map[&groups_key].is_sequence() {
        let mut proxy_members = vec![YamlValue::String("Auto".into())];
        for n in &added_names {
            proxy_members.push(YamlValue::String(n.clone()));
        }
        proxy_members.push(YamlValue::String("DIRECT".into()));

        let auto_members: Vec<YamlValue> = added_names
            .iter()
            .map(|n| YamlValue::String(n.clone()))
            .collect();

        let mut select_group = Mapping::new();
        select_group.insert("name".into(), "Proxy".into());
        select_group.insert("type".into(), "select".into());
        select_group.insert("proxies".into(), YamlValue::Sequence(proxy_members));

        let mut auto_group = Mapping::new();
        auto_group.insert("name".into(), "Auto".into());
        auto_group.insert("type".into(), "url-test".into());
        auto_group.insert("url".into(), "http://www.gstatic.com/generate_204".into());
        auto_group.insert("interval".into(), 300.into());
        auto_group.insert("proxies".into(), YamlValue::Sequence(auto_members));

        map.insert(
            groups_key.clone(),
            YamlValue::Sequence(vec![
                YamlValue::Mapping(select_group),
                YamlValue::Mapping(auto_group),
            ]),
        );
    } else if let Some(groups) = map.get_mut(&groups_key).and_then(YamlValue::as_sequence_mut) {
        for g in groups.iter_mut() {
            let gtype = g.get("type").and_then(YamlValue::as_str).unwrap_or("");
            if matches!(gtype, "select" | "url-test" | "fallback")
                && let Some(members) = g
                    .as_mapping_mut()
                    .and_then(|gm| gm.get_mut(YamlValue::String("proxies".into())))
                    .and_then(YamlValue::as_sequence_mut)
            {
                for n in &added_names {
                    let y = YamlValue::String(n.clone());
                    if !members.contains(&y) {
                        members.push(y);
                    }
                }
            }
        }
    }

    let rules_key = YamlValue::String("rules".into());
    if !map.contains_key(&rules_key) {
        map.insert(
            rules_key,
            YamlValue::Sequence(vec![
                YamlValue::String("IP-CIDR,127.0.0.0/8,DIRECT,no-resolve".into()),
                YamlValue::String("IP-CIDR,192.168.0.0/16,DIRECT,no-resolve".into()),
                YamlValue::String("IP-CIDR,10.0.0.0/8,DIRECT,no-resolve".into()),
                YamlValue::String("GEOIP,CN,DIRECT,no-resolve".into()),
                YamlValue::String("MATCH,Proxy".into()),
            ]),
        );
    }

    let yaml_out = serde_yaml::to_string(&doc).map_err(|e| format!("YAML 序列化失败：{e}"))?;
    Ok((yaml_out, added_names.len()))
}

fn default_mihomo_skeleton() -> YamlValue {
    let mut map = Mapping::new();
    map.insert("mixed-port".into(), 7890.into());
    map.insert("allow-lan".into(), false.into());
    map.insert("mode".into(), "rule".into());
    map.insert("log-level".into(), "info".into());
    map.insert("external-controller".into(), "127.0.0.1:9090".into());
    YamlValue::Mapping(map)
}

fn decode_base64_str(raw: &str) -> Option<String> {
    let cleaned: String = raw.chars().filter(|c| !c.is_whitespace()).collect();
    let bytes = STANDARD
        .decode(&cleaned)
        .or_else(|_| STANDARD_NO_PAD.decode(&cleaned))
        .or_else(|_| URL_SAFE.decode(&cleaned))
        .or_else(|_| URL_SAFE_NO_PAD.decode(&cleaned))
        .ok()?;
    String::from_utf8(bytes).ok()
}

fn percent_decode(raw: &str) -> String {
    let bytes = raw.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let Ok(hex) = std::str::from_utf8(&bytes[i + 1..i + 3])
            && let Ok(val) = u8::from_str_radix(hex, 16)
        {
            out.push(val);
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn query_map(url: &Url) -> HashMap<String, String> {
    url.query_pairs()
        .map(|(k, v)| (k.into_owned(), v.into_owned()))
        .collect()
}

fn fragment_name(url: &Url, fallback: &str) -> String {
    url.fragment()
        .map(percent_decode)
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| fallback.to_owned())
}

fn plain_server(host: &str) -> Result<String, String> {
    if host.is_empty() { return Err("缺少主机".into()); }
    if host.contains(['[', ']', ':']) {
        let ip = host.strip_prefix('[').and_then(|s| s.strip_suffix(']')).unwrap_or(host);
        return ip.parse::<std::net::Ipv6Addr>().map(|addr| addr.to_string())
            .map_err(|_| "IPv6 地址无效，示例 [2001:db8::1]:443".to_owned());
    }
    Ok(host.to_owned())
}

pub fn parse_share_uri(uri: &str, index: usize) -> Result<Mapping, String> {
    let mut node = parse_uri(uri.trim(), index)?;
    let server = plain_server(node.get("server").and_then(YamlValue::as_str).unwrap_or(""))?;
    node.insert("server".into(), server.into());
    if node.get("port").and_then(YamlValue::as_u64) == Some(0) {
        return Err("端口必须在 1 至 65535 之间".into());
    }
    Ok(node)
}

fn parse_uri(uri: &str, index: usize) -> Result<Mapping, String> {
    if let Some(rest) = uri.strip_prefix("vmess://") {
        return parse_vmess(rest, index);
    }
    if let Some(rest) = uri.strip_prefix("ss://") {
        return parse_ss(rest, index);
    }
    let url = Url::parse(uri).map_err(|e| match e {
        url::ParseError::InvalidIpv6Address | url::ParseError::InvalidPort =>
            "地址或端口无效，IPv6 请使用 [2001:db8::1]:443 格式".to_owned(),
        _ => format!("链接格式无效：{e}"),
    })?;
    match url.scheme().to_ascii_lowercase().as_str() {
        "vless" => parse_vless(&url, index),
        "trojan" => parse_trojan(&url, index),
        "anytls" => {
            let mut node = parse_trojan(&url, index)?;
            node.insert("type".into(), "anytls".into());
            if let Some(pass) = url.password() {
                let user = percent_decode(url.username());
                let pass = percent_decode(pass);
                let full = if user.is_empty() { pass } else { format!("{user}:{pass}") };
                node.insert("password".into(), full.into());
            }
            if node["password"].as_str().is_none_or(str::is_empty) {
                return Err("AnyTLS 缺少密码".into());
            }
            if let Some(alpn) = query_map(&url).get("alpn") {
                let values = alpn.split(',').map(str::trim).filter(|s| !s.is_empty())
                    .map(|s| YamlValue::String(s.to_owned())).collect();
                node.insert("alpn".into(), YamlValue::Sequence(values));
            }
            node.insert("name".into(), fragment_name(&url, &format!("AnyTLS-{index}")).into());
            Ok(node)
        }
        "hysteria2" | "hy2" => parse_hysteria2(&url, index),
        "tuic" => parse_tuic(&url, index),
        "socks5" | "socks" => parse_socks5(&url, index),
        other => Err(format!("暂不支持的链接协议 `{other}://`")),
    }
}

fn parse_vmess(rest: &str, index: usize) -> Result<Mapping, String> {
    let decoded = decode_base64_str(rest).ok_or("vmess:// Base64 解码失败")?;
    let v: JsonValue =
        serde_json::from_str(&decoded).map_err(|e| format!("vmess JSON 解析失败：{e}"))?;
    let server = v.get("add").and_then(JsonValue::as_str).ok_or("vmess 缺少 add")?;
    let port: u16 = match v.get("port") {
        Some(JsonValue::Number(n)) => n.as_u64().and_then(|v| u16::try_from(v).ok()).ok_or("vmess port 无效")?,
        Some(JsonValue::String(s)) => s.parse().map_err(|_| "vmess port 无效")?,
        _ => return Err("vmess 缺少 port".into()),
    };
    let uuid = v.get("id").and_then(JsonValue::as_str).ok_or("vmess 缺少 id")?;
    let name = v
        .get("ps")
        .and_then(JsonValue::as_str)
        .filter(|s| !s.trim().is_empty())
        .map(str::to_owned)
        .unwrap_or_else(|| format!("VMess-{index}"));

    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "vmess".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    m.insert("uuid".into(), uuid.into());
    m.insert("alterId".into(), 0.into());
    let cipher = v.get("scy").and_then(JsonValue::as_str).unwrap_or("auto");
    m.insert("cipher".into(), cipher.into());

    let tls = v.get("tls").and_then(JsonValue::as_str).unwrap_or("") == "tls";
    if tls {
        m.insert("tls".into(), true.into());
        if let Some(sni) = v
            .get("sni")
            .and_then(JsonValue::as_str)
            .filter(|s| !s.is_empty())
            .or_else(|| v.get("host").and_then(JsonValue::as_str).filter(|s| !s.is_empty()))
        {
            m.insert("servername".into(), sni.into());
        }
    }
    let net = v.get("net").and_then(JsonValue::as_str).unwrap_or("tcp");
    if net == "ws" {
        m.insert("network".into(), "ws".into());
        let mut ws = Mapping::new();
        ws.insert(
            "path".into(),
            v.get("path").and_then(JsonValue::as_str).unwrap_or("/").into(),
        );
        if let Some(host) = v.get("host").and_then(JsonValue::as_str).filter(|s| !s.is_empty()) {
            let mut hdrs = Mapping::new();
            hdrs.insert("Host".into(), host.into());
            ws.insert("headers".into(), YamlValue::Mapping(hdrs));
        }
        m.insert("ws-opts".into(), YamlValue::Mapping(ws));
    } else if net == "grpc" {
        m.insert("network".into(), "grpc".into());
        let mut grpc = Mapping::new();
        grpc.insert(
            "grpc-service-name".into(),
            v.get("path")
                .and_then(JsonValue::as_str)
                .unwrap_or("GunService")
                .into(),
        );
        m.insert("grpc-opts".into(), YamlValue::Mapping(grpc));
    }
    Ok(m)
}

fn parse_ss(rest: &str, index: usize) -> Result<Mapping, String> {
    let (main_part, name) = match rest.split_once('#') {
        Some((a, b)) => (a, percent_decode(b)),
        None => (rest, format!("SS-{index}")),
    };
    let main_part = main_part.split('?').next().unwrap_or(main_part);
    let (cipher, password, server, port) = if let Some((userinfo, hostport)) = main_part.split_once('@') {
        let decoded = decode_base64_str(userinfo).unwrap_or_else(|| percent_decode(userinfo));
        let (c, p) = decoded.split_once(':').ok_or("ss:// 缺少 cipher:password")?;
        let (h, pt) = split_host_port(hostport)?;
        (c.to_owned(), p.to_owned(), h, pt)
    } else {
        let decoded = decode_base64_str(main_part).ok_or("ss:// Base64 解码失败")?;
        let (cred, hostport) = decoded.rsplit_once('@').ok_or("ss:// 格式无效")?;
        let (c, p) = cred.split_once(':').ok_or("ss:// 缺少 cipher:password")?;
        let (h, pt) = split_host_port(hostport)?;
        (c.to_owned(), p.to_owned(), h, pt)
    };
    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "ss".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    m.insert("cipher".into(), cipher.into());
    m.insert("password".into(), password.into());
    Ok(m)
}

fn split_host_port(raw: &str) -> Result<(String, u16), String> {
    let (h, p) = raw.trim_end_matches('/').rsplit_once(':').ok_or("缺少端口")?;
    let port: u16 = p.parse().map_err(|_| "端口无效")?;
    Ok((plain_server(h)?, port))
}

fn parse_vless(url: &Url, index: usize) -> Result<Mapping, String> {
    let uuid = percent_decode(url.username());
    let server = url.host_str().ok_or("vless 缺少主机")?.to_owned();
    let port = url.port().unwrap_or(443);
    let q = query_map(url);
    let name = fragment_name(url, &format!("VLESS-{index}"));

    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "vless".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    m.insert("uuid".into(), uuid.into());

    let sec = q.get("security").map(String::as_str).unwrap_or("");
    if sec == "tls" || sec == "reality" {
        m.insert("tls".into(), true.into());
    }
    if let Some(sni) = q.get("sni").filter(|s| !s.is_empty()) {
        m.insert("servername".into(), sni.clone().into());
    }
    if let Some(fp) = q.get("fp").filter(|s| !s.is_empty()) {
        m.insert("client-fingerprint".into(), fp.clone().into());
    }
    if let Some(flow) = q.get("flow").filter(|s| !s.is_empty()) {
        m.insert("flow".into(), flow.clone().into());
    }
    if sec == "reality" {
        let mut ropts = Mapping::new();
        if let Some(pbk) = q.get("pbk") {
            ropts.insert("public-key".into(), pbk.clone().into());
        }
        if let Some(sid) = q.get("sid") {
            ropts.insert("short-id".into(), sid.clone().into());
        }
        m.insert("reality-opts".into(), YamlValue::Mapping(ropts));
    }
    apply_transport_opts(&mut m, &q);
    Ok(m)
}

fn parse_trojan(url: &Url, index: usize) -> Result<Mapping, String> {
    let password = percent_decode(url.username());
    let server = url.host_str().ok_or("trojan 缺少主机")?.to_owned();
    let port = url.port().unwrap_or(443);
    let q = query_map(url);
    let name = fragment_name(url, &format!("Trojan-{index}"));

    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "trojan".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    m.insert("password".into(), password.into());
    if let Some(sni) = q.get("sni").or_else(|| q.get("peer")).filter(|s| !s.is_empty()) {
        m.insert("sni".into(), sni.clone().into());
    }
    if q.get("allowInsecure").is_some_and(|v| v == "1" || v == "true") {
        m.insert("skip-cert-verify".into(), true.into());
    }
    apply_transport_opts(&mut m, &q);
    Ok(m)
}

fn parse_hysteria2(url: &Url, index: usize) -> Result<Mapping, String> {
    let password = percent_decode(url.username());
    let server = url.host_str().ok_or("hysteria2 缺少主机")?.to_owned();
    let port = url.port().unwrap_or(443);
    let q = query_map(url);
    let name = fragment_name(url, &format!("Hy2-{index}"));

    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "hysteria2".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    m.insert("password".into(), password.into());
    if let Some(sni) = q.get("sni").filter(|s| !s.is_empty()) {
        m.insert("sni".into(), sni.clone().into());
    }
    if let Some(obfs) = q.get("obfs").filter(|s| !s.is_empty()) {
        m.insert("obfs".into(), obfs.clone().into());
    }
    if let Some(obfs_pw) = q.get("obfs-password").filter(|s| !s.is_empty()) {
        m.insert("obfs-password".into(), obfs_pw.clone().into());
    }
    if let Some(mport) = q.get("mport").filter(|s| !s.is_empty()) {
        m.insert("ports".into(), mport.clone().into());
    }
    if q.get("insecure").is_some_and(|v| v == "1" || v == "true") {
        m.insert("skip-cert-verify".into(), true.into());
    }
    Ok(m)
}

fn parse_tuic(url: &Url, index: usize) -> Result<Mapping, String> {
    let uuid = percent_decode(url.username());
    let password = url.password().map(percent_decode).unwrap_or_default();
    let server = url.host_str().ok_or("tuic 缺少主机")?.to_owned();
    let port = url.port().unwrap_or(443);
    let q = query_map(url);
    let name = fragment_name(url, &format!("TUIC-{index}"));

    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "tuic".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    m.insert("uuid".into(), uuid.into());
    m.insert("password".into(), password.into());
    if let Some(sni) = q.get("sni").filter(|s| !s.is_empty()) {
        m.insert("sni".into(), sni.clone().into());
    }
    if let Some(alpn) = q.get("alpn").filter(|s| !s.is_empty()) {
        let list: Vec<YamlValue> = alpn
            .split(',')
            .map(|s| YamlValue::String(s.trim().to_owned()))
            .collect();
        m.insert("alpn".into(), YamlValue::Sequence(list));
    }
    Ok(m)
}

fn parse_socks5(url: &Url, index: usize) -> Result<Mapping, String> {
    let server = url.host_str().ok_or("socks5 缺少主机")?.to_owned();
    let port = url.port().unwrap_or(1080);
    let name = fragment_name(url, &format!("SOCKS5-{index}"));

    let mut m = Mapping::new();
    m.insert("name".into(), name.into());
    m.insert("type".into(), "socks5".into());
    m.insert("server".into(), server.into());
    m.insert("port".into(), port.into());
    if !url.username().is_empty() {
        m.insert("username".into(), percent_decode(url.username()).into());
    }
    if let Some(pass) = url.password() {
        m.insert("password".into(), percent_decode(pass).into());
    }
    Ok(m)
}

fn apply_transport_opts(m: &mut Mapping, q: &HashMap<String, String>) {
    let net = q.get("type").map(String::as_str).unwrap_or("tcp");
    if matches!(net, "xhttp" | "splithttp") {
        m.insert("network".into(), "xhttp".into());
        let mut opts = Mapping::new();
        for key in ["path", "host", "mode"] {
            if let Some(value) = q.get(key).filter(|s| !s.is_empty()) {
                opts.insert(key.into(), value.clone().into());
            }
        }
        m.insert("xhttp-opts".into(), YamlValue::Mapping(opts));
    } else if matches!(net, "ws" | "httpupgrade") {
        m.insert("network".into(), net.into());
        let mut ws = Mapping::new();
        ws.insert(
            "path".into(),
            q.get("path").cloned().unwrap_or_else(|| "/".to_owned()).into(),
        );
        if let Some(host) = q.get("host").filter(|s| !s.is_empty()) {
            let mut hdrs = Mapping::new();
            hdrs.insert("Host".into(), host.clone().into());
            ws.insert("headers".into(), YamlValue::Mapping(hdrs));
        }
        m.insert("ws-opts".into(), YamlValue::Mapping(ws));
    } else if net == "grpc" {
        m.insert("network".into(), "grpc".into());
        let mut grpc = Mapping::new();
        grpc.insert(
            "grpc-service-name".into(),
            q.get("serviceName")
                .cloned()
                .unwrap_or_else(|| "GunService".to_owned())
                .into(),
        );
        m.insert("grpc-opts".into(), YamlValue::Mapping(grpc));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ipv6_authorities_are_not_yaml_hosts() {
        for link in [
            "vless://id@[2001:db8::1]:443?security=tls&sni=edge.test#V6",
            "trojan://pw@[2001:db8::1]:443#t",
            "ss://YWVzLTI1Ni1nY206cHc@[2001:db8::1]:443/?plugin=test",
            "socks5://[2001:db8::1]:443",
            "tuic://id:pw@[2001:db8::1]:443",
            "hy2://pw@[2001:db8::1]:443",
            "anytls://pw@[2001:db8::1]:443?sni=edge.test",
        ] {
            let node = parse_share_uri(link, 1).unwrap();
            assert_eq!(node["server"], "2001:db8::1");
            assert_eq!(node["port"], 443);
        }
        let vm = format!("vmess://{}", STANDARD.encode(r#"{"add":"[2001:db8::1]","id":"id","port":"443"}"#));
        assert_eq!(parse_share_uri(&vm, 1).unwrap()["server"], "2001:db8::1");
        assert!(parse_share_uri("ss://aes-256-gcm:pw@[::1:443", 1).is_err());
        assert!(parse_share_uri("socks5://[::1]:0", 1).is_err());
    }

    #[test]
    fn parses_multi_protocol_share_links_and_merges_yaml() {
        let raw = "\
vless://b831381d-6324-4d53-ad4f-8cda48b30811@example.com:443?security=reality&sni=www.microsoft.com&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=01234567&type=grpc&serviceName=grpc#Reality-US
hysteria2://my-pass@hy2.example.com:443?sni=hy2.example.com&insecure=1#Hy2-JP
ss://YWVzLTI1Ni1nY206cGFzc3dvcmQ=@ss.example.com:8388#SS-SG
trojan://secret@tr.example.com:443?sni=tr.example.com#Trojan-HK
tuic://b831381d-6324-4d53-ad4f-8cda48b30811:pass@tuic.example.com:443?sni=tuic.example.com&alpn=h3#TUIC-UK
";
        let res = process_import(raw, None).unwrap();
        assert_eq!(res["added"], 5);
        let yaml = res["yaml"].as_str().unwrap();
        assert!(yaml.contains("Reality-US"));
        assert!(yaml.contains("Hy2-JP"));
        assert!(yaml.contains("SS-SG"));
        assert!(yaml.contains("Trojan-HK"));
        assert!(yaml.contains("TUIC-UK"));
        assert!(yaml.contains("external-controller"));
    }
}

#[test]
fn share_transport_options() {
    let node = parse_uri("anytls://:test@localhost?alpn=h2,http%2F1.1", 1).unwrap();
    assert_eq!(node["password"], "test");
    assert_eq!(node["alpn"][1], "http/1.1");
    for network in ["xhttp", "httpupgrade"] {
        let node = parse_uri(&format!("trojan://test@localhost?type={network}&path=%2Fp"), 1).unwrap();
        assert_eq!(node["network"], network);
        let opts = if network == "xhttp" { "xhttp-opts" } else { "ws-opts" };
        assert_eq!(node[opts]["path"], "/p");
    }
}
