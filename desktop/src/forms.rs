use crate::{
    controller::Result,
    prefs::Prefs,
    ui::{Desktop, FormRow as Row},
};
use serde_yaml::{Mapping, Value as V};
use slint::{Model, ModelRc, VecModel};
use toml_edit::{ArrayOfTables, DocumentMut, Item, Table, value};
fn row(key: &str, title: &str, ty: &str, text: &str) -> Row {
    Row {
        key: key.into(),
        title: title.into(),
        ty: ty.into(),
        content: text.into(),
        origin: -1,
        ..Default::default()
    }
}
const OPTIONS: [(&str, &str, &str); 13] = [
    ("mixed-port", "Mixed 端口", "number"),
    ("mode", "运行模式", "mode"),
    ("ipv6", "IPv6", "switch"),
    ("log-level", "日志级别", "level"),
    ("tcp-concurrent", "并发连接", "switch"),
    ("unified-delay", "统一延迟", "switch"),
    ("find-process-mode", "进程匹配", "process"),
    ("dns", "DNS", "map"),
    ("hosts", "主机映射", "map"),
    ("rules", "全局规则 · 按顺序", "list"),
    ("prepend-rules", "前置个人规则", "list"),
    ("tun", "TUN · 手动开启", "map"),
    ("authentication", "认证 · 用户名:密码", "list"),
];
fn flatten(rows: &mut Vec<Row>, v: &V, depth: i32, secret: bool) -> Result<()> {
    if depth > 12 {
        return Err("嵌套过深，请保留原文".into());
    }
    let mut push = |k: &str, x: &V, entry: bool| -> Result<()> {
        let (ty, text) = match x {
            V::Bool(b) => ("bool", b.to_string()),
            V::String(s) if k != "script" && k != "body" && !s.contains(['\n', '\r']) => {
                ("text", s.clone())
            }
            V::String(s) => ("multiline", s.clone()),
            V::Number(n) => ("number", n.to_string()),
            V::Sequence(_) => ("list", String::new()),
            V::Mapping(_) => ("map", String::new()),
            V::Null => ("null", String::new()),
            _ => return Err("此值需要使用原文".into()),
        };
        let mut r = row(k, "", ty, &text);
        r.depth = depth;
        r.entry = entry;
        r.secret = secret;
        rows.push(r);
        flatten(rows, x, depth + 1, secret)
    };
    match v {
        V::Sequence(a) => {
            for x in a {
                push("", x, false)?
            }
        }
        V::Mapping(m) => {
            for (k, x) in m {
                push(k.as_str().ok_or("非文本键请使用原文")?, x, true)?
            }
        }
        _ => {}
    }
    Ok(())
}
fn prefs(raw: &str) -> Result<Vec<Row>> {
    let p = Prefs::parse(raw.as_bytes())?;
    let mut rows = vec![
        row(
            "delay_timeout_ms",
            "测速超时 · 毫秒",
            "number",
            &p.delay_timeout_ms.to_string(),
        ),
        row("guard", "系统代理守卫", "bool", &p.guard.to_string()),
        row(
            "allow_lan",
            "允许局域网 · 需要认证",
            "bool",
            &p.allow_lan.to_string(),
        ),
        row("bypass", "绕过地址 · 分号分隔", "text", &p.bypass),
        row(
            "auto_kernel",
            "每日检查并自动换核",
            "bool",
            &p.auto_kernel.to_string(),
        ),
        row(
            "manual_kernel",
            "使用手动更新的内核",
            "bool",
            &p.manual_kernel.to_string(),
        ),
    ];
    for (key, title, ty) in OPTIONS {
        let v = p.override_yaml.get(key);
        let text = match v {
            None => String::new(),
            Some(V::Bool(b)) if ty == "switch" => b.to_string(),
            Some(V::String(s)) if matches!(ty, "mode" | "level" | "process") => s.clone(),
            Some(V::Number(n)) if ty == "number" => n.to_string(),
            Some(V::Mapping(_)) if ty == "map" => "on".into(),
            Some(V::Sequence(_)) if ty == "list" => "on".into(),
            _ => return Err("覆盖项格式特殊，请用原文".into()),
        };
        let mut r = row(key, title, ty, &text);
        r.optional = true;
        r.secret = key == "authentication";
        rows.push(r);
        if let Some(v) = v {
            flatten(&mut rows, v, 1, key == "authentication")?
        }
    }
    Ok(rows)
}
fn subtree(rows: &[Row], i: &mut usize) -> Result<V> {
    let r = &rows[*i];
    *i += 1;
    let s = r.content.as_str();
    Ok(match r.ty.as_str() {
        "number" => V::Number(serde_yaml::from_str(s).map_err(|_| "请填写有效数字")?),
        "bool" | "switch" => V::Bool(s.parse().map_err(|_| "需要开关值")?),
        "null" => V::Null,
        "map" | "list" => {
            let mut m = Mapping::new();
            let mut a = Vec::new();
            while *i < rows.len() && rows[*i].depth > r.depth {
                let child = &rows[*i];
                if child.depth != r.depth + 1 {
                    return Err("层级不连续".into());
                }
                let v = subtree(rows, i)?;
                if r.ty == "map" {
                    let k = child.key.trim();
                    if k.is_empty() || m.insert(k.into(), v).is_some() {
                        return Err("请检查空白或重复的字段名".into());
                    }
                } else {
                    a.push(v)
                }
            }
            if r.ty == "map" {
                V::Mapping(m)
            } else {
                V::Sequence(a)
            }
        }
        _ => V::String(s.into()),
    })
}
fn settings(rows: &[Row]) -> Result<String> {
    let (mut m, mut over) = (Mapping::new(), Mapping::new());
    let mut i = 0;
    while i < rows.len() {
        let r = &rows[i];
        if r.depth != 0 {
            return Err("设置层级错误".into());
        }
        if r.optional && r.content.is_empty() {
            i += 1;
            continue;
        }
        let v = subtree(rows, &mut i)?;
        if r.optional { &mut over } else { &mut m }.insert(r.key.as_str().into(), v);
    }
    m.insert("override_yaml".into(), V::Mapping(over));
    let s = serde_yaml::to_string(&m).map_err(|_| "设置转换失败")?;
    Prefs::parse(s.as_bytes())?;
    Ok(s)
}

fn document(raw: &str) -> Result<DocumentMut> {
    raw.trim_start_matches('\u{feff}')
        .parse()
        .map_err(|_| "TOML 语法有误，请检查原文".into())
}
fn native(raw: &str) -> Result<Vec<Row>> {
    let doc = document(raw)?;
    let mut rows = vec![];
    for (key, title, ty) in [
        ("socks5", "SOCKS5", "text"),
        ("http_connect", "HTTP CONNECT", "text"),
        ("default_action", "默认动作", "action"),
    ] {
        rows.push(row(
            key,
            title,
            ty,
            doc.get(key)
                .and_then(Item::as_str)
                .ok_or("请先填写双端口和默认动作")?,
        ));
    }
    if let Some(items) = doc.get("rules") {
        let mut add = |i: usize, t: &dyn toml_edit::TableLike| -> Result<()> {
            let get = |k: &str| t.get(k).and_then(Item::as_str).ok_or("规则字段不完整");
            let mut r = row(get("match")?, get("action")?, "rule", get("value")?);
            r.origin = i as i32;
            rows.push(r);
            Ok(())
        };
        if let Some(a) = items.as_array_of_tables() {
            for (i, t) in a.iter().enumerate() {
                add(i, t)?
            }
        } else if let Some(a) = items.as_array() {
            for (i, t) in a.iter().enumerate() {
                add(i, t.as_inline_table().ok_or("规则需为表")?)?
            }
        } else {
            return Err("请检查 rules 数组".into());
        }
    }
    Ok(rows)
}
fn replace(t: &mut Table, k: &str, s: &str) {
    if t.get(k).and_then(Item::as_str) == Some(s) {
        return;
    }
    let mut v = value(s);
    if let Some(prev) = t.get(k).and_then(Item::as_value) {
        *v.as_value_mut().unwrap().decor_mut() = prev.decor().clone();
    }
    t.insert(k, v);
}
fn render(raw: &str, rows: &[Row]) -> Result<String> {
    if native(raw)?.as_slice() == rows {
        return Ok(raw.to_owned());
    }
    let mut doc = document(raw)?;
    for r in &rows[..3] {
        replace(doc.as_table_mut(), &r.key, r.content.trim());
    }
    let prev = doc.remove("rules");
    let mut rules = ArrayOfTables::new();
    for r in &rows[3..] {
        let mut t = if r.origin < 0 {
            Table::new()
        } else {
            let i = r.origin as usize;
            prev.as_ref()
                .and_then(|p| p.as_array_of_tables()?.get(i).cloned())
                .or_else(|| {
                    prev.as_ref()?
                        .as_array()?
                        .get(i)?
                        .as_inline_table()
                        .cloned()
                        .map(|t| t.into_table())
                })
                .ok_or("规则位置已变动，请重新载入")?
        };
        if r.content.trim().is_empty() {
            return Err("匹配值不能为空".into());
        }
        t.set_position(None);
        replace(&mut t, "match", &r.key);
        replace(&mut t, "value", r.content.trim());
        replace(&mut t, "action", &r.title);
        rules.push(t);
    }
    if !rules.is_empty() {
        doc.insert("rules", Item::ArrayOfTables(rules));
    }
    let mut s = doc.to_string();
    if raw.starts_with('\u{feff}') {
        s.insert(0, '\u{feff}')
    }
    if raw.contains("\r\n") {
        s = s.replace("\r\n", "\n").replace('\n', "\r\n")
    }
    Ok(s)
}

fn cycle(current: &str, list: &[&str]) -> String {
    list[list
        .iter()
        .position(|s| *s == current)
        .map_or(0, |i| (i + 1) % list.len())]
    .to_string()
}
fn end(rows: &[Row], idx: usize) -> usize {
    (idx + 1..rows.len())
        .find(|i| rows[*i].depth <= rows[idx].depth)
        .unwrap_or(rows.len())
}
fn mutate(r: &mut Vec<Row>, op: &str, i: usize) -> Result<()> {
    if op == "add-rule" {
        r.insert(3, row("domain", "reject", "rule", "example.invalid"));
        return Ok(());
    }
    if i >= r.len() {
        return Ok(());
    }
    let stop = end(r, i);
    let ty = r[i].ty.clone();
    match op {
        "add" => {
            if r[i].optional {
                r[i].content = "on".into()
            }
            let mut n = row("", "", "text", "");
            n.depth = r[i].depth + 1;
            n.entry = ty == "map";
            n.secret = r[i].secret;
            if n.depth > 10 {
                return Err("已达到最大嵌套层数".into());
            }
            r.insert(stop, n);
        }
        "reset" => {
            r.drain(i + 1..stop);
            r[i].content = "".into()
        }
        "del" => {
            let parent = (0..i).rev().find(|j| r[*j].depth < r[i].depth);
            r.drain(i..stop);
            if let Some(j) = parent
                && r[j].optional
                && end(r, j) == j + 1
            {
                r[j].content = "".into();
            }
        }
        "up" if i > 0 => {
            if let Some(p) = (0..i).rev().find(|j| r[*j].depth <= r[i].depth)
                && r[p].depth == r[i].depth
                && (ty != "rule" || p >= 3)
            {
                r[p..stop].rotate_right(stop - i)
            }
        }
        "down" if stop < r.len() && r[stop].depth == r[i].depth => {
            let last = end(r, stop);
            r[i..last].rotate_left(stop - i)
        }
        "match" => r[i].key = cycle(&r[i].key, &["domain", "domain_suffix", "ip_cidr"]).into(),
        "target" => r[i].title = cycle(&r[i].title, &["direct", "reject"]).into(),
        "type" => {
            if stop > i + 1 {
                return Err("请先移除子项".into());
            }
            if !r[i].content.is_empty() && ty != "bool" {
                return Err("请先清空该项或删除后重新添加".into());
            }
            r[i].content = "".into();
            r[i].ty = cycle(&ty, &["text", "number", "bool", "list", "map", "null"]).into();
            if r[i].ty == "bool" {
                r[i].content = "false".into()
            }
        }
        "toggle" => {
            let list: &[&str] = match ty.as_str() {
                "switch" => &["", "true", "false"],
                "bool" => &["true", "false"],
                "mode" => &["", "rule", "global", "direct"],
                "level" => &["", "info", "warning", "error", "debug", "silent"],
                "process" => &["", "always", "strict", "off"],
                "action" => &["direct", "reject"],
                _ => return Ok(()),
            };
            r[i].content = cycle(&r[i].content, list).into();
        }
        _ => {}
    }
    Ok(())
}
fn set(w: &Desktop, rows: Vec<Row>) {
    w.set_fields(ModelRc::new(VecModel::from(rows)))
}
fn rewrite(raw: &str) -> Result<Vec<Row>> {
    let doc: V = serde_yaml::from_str(raw).map_err(|_| "重写 YAML 无效")?;
    if !doc.is_mapping() {
        return Err("重写需要配置对象".into());
    }
    let mut r = vec![row("", "重写配置", "map", "")];
    flatten(&mut r, &doc, 1, false)?;
    Ok(r)
}
fn load(w: &Desktop) -> Result<()> {
    let raw = w.get_draft();
    let rows = if w.get_kind() == "prefs" {
        prefs(&raw)?
    } else if w.get_kind() == "rewrite" {
        rewrite(&raw)?
    } else {
        native(&raw)?
    };
    set(w, rows);
    w.set_raw_mode(false);
    Ok(())
}
pub fn init(w: &Desktop) {
    w.set_form_error("".into());
    w.set_raw_mode(true);
    set(w, vec![]);
    if matches!(w.get_kind().as_str(), "prefs" | "toml" | "native")
        && let Err(e) = load(w)
    {
        w.set_form_error(e.into())
    }
}
pub fn act(w: &Desktop, op: &str, i: usize, s: slint::SharedString) -> Result<()> {
    w.set_form_error("".into());
    if op == "clear" {
        set(w, vec![]);
        return Ok(());
    }
    if op == "swap" && w.get_raw_mode() {
        return load(w);
    }
    let m = w.get_fields();
    if matches!(op, "key" | "value") {
        if let Some(mut r) = m.row_data(i) {
            if op == "key" {
                r.key = s
            } else {
                r.content = s
            }
            m.set_row_data(i, r);
        }
        return Ok(());
    }
    let mut r: Vec<_> = m.iter().collect();
    if matches!(op, "swap" | "save" | "copy" | "apply" | "write" | "stash") {
        let kind = w.get_kind();
        let v = if w.get_raw_mode() {
            w.get_draft().to_string()
        } else if kind == "prefs" {
            settings(&r)?
        } else if kind == "rewrite" {
            serde_yaml::to_string(&subtree(&r, &mut 0)?).map_err(|_| "重写转换失败")?
        } else {
            render(&w.get_draft(), &r)?
        };
        if op == "swap" {
            w.set_draft(v.into());
            set(w, vec![]);
            w.set_raw_mode(true)
        } else if op == "stash" {
            w.invoke_command(format!("stash:toml:{v}").into());
        } else if op == "write" {
            w.set_draft(v.into());
            w.set_raw_mode(true);
            set(w, vec![]);
            w.invoke_command("write-toml".into())
        } else {
            let cmd = match kind.as_str() {
                "rewrite" => "ext:save:",
                "prefs" => "ext:prefs:",
                "native" => "ext:native:",
                _ if op == "copy" => "copy-toml:",
                _ if op == "apply" => "apply-toml:",
                _ => "toml:",
            };
            w.invoke_command(format!("{cmd}{v}").into())
        }
        return Ok(());
    }
    mutate(&mut r, op, i)?;
    set(w, r);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn toml_round_trip_and_order() {
        let raw = "\u{feff}# config\r\nsocks5 = '127.0.0.1:1001'\r\nhttp_connect = '127.0.0.1:1002'\r\ndefault_action = 'direct'\r\n[[rules]]\r\nmatch = 'domain'\r\nvalue = 'example.invalid' # retained\r\naction = 'reject'\r\n[dns]\r\nenable = false\r\n";
        let mut rows = native(raw).unwrap();
        mutate(&mut rows, "add-rule", 0).unwrap();
        rows[3].key = "ip_cidr".into();
        rows[3].content = "2001:db8::/32".into();
        mutate(&mut rows, "down", 3).unwrap();
        rows[3].content = "edited.invalid".into();
        let out = render(raw, &rows).unwrap();
        assert!(out.starts_with("\u{feff}# config\r\n"));
        assert!(out.contains("# retained"));
        let parsed = native(&out).unwrap();
        assert_eq!(parsed[3].content, "edited.invalid");
        assert_eq!(parsed[4].content, "2001:db8::/32");
        assert!(out.contains("[dns]\r\nenable = false"));
        assert!(
            crate::library::convert_toml(&out)
                .unwrap()
                .contains("IP-CIDR6")
        );
        mutate(&mut rows, "del", 3).unwrap();
        mutate(&mut rows, "del", 3).unwrap();
        assert_eq!(native(&render(raw, &rows).unwrap()).unwrap().len(), 3);
    }
    #[test]
    fn rewrite_nested_script() {
        let raw =
            "scripts:\n - name: example\n   enabled: true\n   script: |\n     js: return 1;\n";
        let mut r = rewrite(raw).unwrap();
        let i = r.iter().position(|x| x.key == "script").unwrap();
        assert_eq!(r[i].ty, "multiline");
        r[i].content = "js: return 2;".into();
        assert_eq!(
            subtree(&r, &mut 0).unwrap()["scripts"][0]["script"],
            "js: return 2;"
        );
    }
    #[test]
    fn inline_rules_preserve_extensions() {
        let raw = "socks5='127.0.0.1:1001'\nhttp_connect='127.0.0.1:1002'\ndefault_action='reject'\nrules=[{match='domain',value='a.invalid',action='direct',future=true}]\n";
        let mut r = native(raw).unwrap();
        mutate(&mut r, "target", 3).unwrap();
        let v: toml::Value = toml::from_str(&render(raw, &r).unwrap()).unwrap();
        assert_eq!(v["rules"][0]["future"].as_bool(), Some(true));
        assert_eq!(v["rules"][0]["action"].as_str(), Some("reject"));
    }
    #[test]
    fn settings_typed_nested_roundtrip() {
        let mut r=prefs("override_yaml:\n  hosts: {test.invalid: '::1'}\n  dns: {enable: false, nameserver: [a, b]}\n  authentication: ['sample:test']\n  rules: ['MATCH,REJECT']\n").unwrap();
        assert!(r.iter().any(|x| x.secret && x.content == "sample:test"));
        let idx = r.iter().position(|x| x.content == "b").unwrap();
        mutate(&mut r, "up", idx).unwrap();
        let k = r.iter().position(|x| x.key == "ipv6").unwrap();
        mutate(&mut r, "toggle", k).unwrap();
        let p = Prefs::parse(settings(&r).unwrap().as_bytes()).unwrap();
        assert_eq!(p.override_yaml["dns"]["nameserver"][0], "b");
        assert_eq!(p.override_yaml["hosts"]["test.invalid"], "::1");
        assert_eq!(p.override_yaml["ipv6"], true);
        let j = r.iter().position(|x| x.key == "hosts").unwrap();
        mutate(&mut r, "add", j).unwrap();
        assert!(settings(&r).is_err());
        r[j + 2].key = "test.invalid".into();
        assert!(settings(&r).is_err());
        mutate(&mut r, "reset", j).unwrap();
        assert!(!settings(&r).unwrap().contains("hosts"));
        r[0].content = "900".into();
        assert!(settings(&r).is_err());
    }
}
