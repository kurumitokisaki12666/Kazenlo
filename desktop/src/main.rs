#![windows_subsystem = "windows"]
mod app;
mod controller;
#[path = "../../native/src/dialog.rs"]
mod dialog;
mod engine;
mod flags;
mod forms;
mod glass;
#[allow(dead_code)]
mod http {
    include!("../../native/src/http.rs");
}
mod history;
mod library;
mod login;
mod measure;
mod prefs;
mod purity;
mod wire;
#[allow(dead_code)]
mod nodes {
    include!("../../native/src/nodes.rs");
}
mod kernel;
#[path = "../../native/src/update.rs"]
mod kernel_fetch;
#[allow(dead_code)]
#[path = "../../native/src/sysproxy.rs"]
mod sysproxy;
mod traffic;
mod ui;
mod upgrade;
mod vault;
use app::Event;
use slint::ComponentHandle;
use std::{fs, path::PathBuf};

fn confirm_tun() -> bool {
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    let message:Vec<_>="启用 TUN 需要管理员权限。若配置没有指定 route-address，将接管全局流量。请先关闭其他 VPN 或 TUN。继续吗？\0".encode_utf16().collect();
    let title: Vec<_> = "Kazenlo · TUN\0".encode_utf16().collect();
    unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            message.as_ptr(),
            title.as_ptr(),
            MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2,
        ) == IDYES
    }
}

fn data_home(local: &std::path::Path) -> PathBuf {
    let current = local.join("KazenloDesktop");
    let old = local.join("KazenloRustPreview");
    let populated = |p: &PathBuf| match fs::read_dir(p) {
        Ok(mut entries) => entries.any(|e| {
            e.is_err()
                || e.is_ok_and(|e| {
                    let path = e.path();
                    path.is_file()
                        && (path.extension().is_some_and(|x| x == "kz" || x == "kzp")
                            || e.file_name() == "state.json")
                })
        }),
        Err(e) => e.kind() != std::io::ErrorKind::NotFound,
    };
    if populated(&current) || !populated(&old) {
        current
    } else {
        old
    }
}
fn disposable_check(name: &str) -> bool {
    name.strip_suffix(".validate.yaml")
        .is_some_and(|id| id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit()))
}
#[test]
fn prefer_current_data() {
    let base = library::new_path(&std::env::temp_dir()).unwrap();
    let old = base.join("KazenloRustPreview");
    let new = base.join("KazenloDesktop");
    fs::create_dir_all(&new).unwrap();
    fs::create_dir_all(&old).unwrap();
    fs::write(old.join("prefs.kzp"), b"old").unwrap();
    assert_eq!(data_home(&base), old);
    fs::write(new.join("sample.kz"), b"current").unwrap();
    assert_eq!(data_home(&base), new);
    assert!(disposable_check(
        "abcdef0123456789abcdef0123456789.validate.yaml"
    ));
    assert!(!disposable_check("my.validate.yaml"));
    fs::remove_dir_all(base).unwrap();
}
fn confirm_exit(editing: bool) -> bool {
    if !editing {
        return true;
    }
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    let msg: Vec<_> = "编辑器仍打开，未保存的修改可能丢失。确定退出？\0"
        .encode_utf16()
        .collect();
    unsafe {
        MessageBoxW(
            std::ptr::null_mut(),
            msg.as_ptr(),
            windows_sys::w!("Kazenlo"),
            MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING,
        ) == IDYES
    }
}
fn run() -> Result<(), String> {
    let local = PathBuf::from(std::env::var_os("LOCALAPPDATA").ok_or("找不到本地应用目录")?);
    let exe = std::env::current_exe().map_err(|_| "无法定位客户端")?;

    let home = if let Some(path) = std::env::var_os("KAZENLO_DATA_DIR") {
        let dir = PathBuf::from(path);
        if !dir.is_absolute() {
            return Err("数据目录必须是绝对路径".into());
        }
        dir
    } else if exe.with_file_name("portable.enabled").is_file() {
        exe.with_file_name("Data")
    } else {
        data_home(&local)
    };
    fs::create_dir_all(&home).map_err(|_| "无法建立配置目录")?;
    let lock = fs::File::create(home.join("session.lock")).map_err(|_| "无法打开会话锁")?;
    match lock.try_lock() {
        Ok(()) => {}
        Err(fs::TryLockError::WouldBlock) => {
            return fs::write(home.join("show"), b"").map_err(|_| "请从系统托盘打开Kazenlo".into());
        }
        Err(_) => return Err("无法锁定当前会话".into()),
    }
    purity::clean_stale(&home);
    if let Ok(files) = fs::read_dir(&home) {
        for e in files
            .flatten()
            .filter(|e| disposable_check(&e.file_name().to_string_lossy()))
        {
            let _ = fs::remove_file(e.path());
        }
    }
    for name in ["session.yaml", "reload.yaml", "validate.yaml"] {
        let _ = fs::remove_file(home.join(name));
    }
    let w = ui::Desktop::new().map_err(|e| e.to_string())?;
    w.global::<ui::Palette>().on_lens(glass::render);
    w.on_inspect(glass::inspect);
    let weak_editor = w.as_weak();
    w.on_form_op(move |op, i, s| {
        if let Some(w) = weak_editor.upgrade() {
            if w.get_validating() || w.get_fetching() {
                return;
            }
            if matches!(
                op.as_str(),
                "value" | "add" | "del" | "toggle" | "reset" | "add-rule"
            ) {
                w.set_modified(true)
            }
        }
        if let Some(w) = weak_editor.upgrade()
            && !w.get_validating()
            && let Err(e) = forms::act(&w, &op, i as usize, s)
        {
            w.set_form_error(e.into())
        }
    });
    let weak_editor = w.as_weak();
    w.on_rule_op(move |op, i, line| {
        use slint::Model;
        let Some(w) = weak_editor.upgrade() else {
            return;
        };
        if w.get_validating() {
            return;
        }
        if !matches!(op.as_str(), "clear" | "swap" | "save") {
            w.set_modified(true)
        }
        let model = w.get_rule_lines();
        let i = i as usize;
        if op == "change" {
            if i < model.row_count() {
                model.set_row_data(i, line);
            }
            return;
        }
        let mut rows: Vec<_> = model.iter().collect();
        match op.as_str() {
            "clear" => rows.clear(),
            "add" => rows.insert(0, "DOMAIN,example.invalid,REJECT".into()),
            "up" if i > 0 && i < rows.len() => rows.swap(i, i - 1),
            "down" if i + 1 < rows.len() => rows.swap(i, i + 1),
            "delete" if i < rows.len() => {
                rows.remove(i);
            }
            "swap" if w.get_raw_mode() => {
                rows = w
                    .get_draft()
                    .lines()
                    .map(slint::SharedString::from)
                    .collect();
                w.set_raw_mode(false);
            }
            "save" | "swap" => {
                let doc = rows
                    .iter()
                    .map(|r| r.as_str())
                    .collect::<Vec<_>>()
                    .join("\n");
                if op == "save" {
                    w.invoke_command(format!("ext:rules:{doc}").into());
                } else {
                    w.set_draft(doc.into());
                    w.set_raw_mode(true);
                }
                return;
            }
            _ => return,
        }
        w.set_rule_lines(slint::ModelRc::new(slint::VecModel::from(rows)));
    });
    let tray = ui::Tray::new().map_err(|e| e.to_string())?;
    let (tx, rx) = std::sync::mpsc::channel();
    let weak = w.as_weak();
    let sender = tx.clone();
    w.on_command(move |cmd| {
        let Some(w) = weak.upgrade() else { return };
        if (w.get_validating() || w.get_fetching()) && app::mutates_config(cmd.as_str()) {
            w.set_busy(false);
            w.set_message("正在校验，请稍候".into());
            return;
        }
        if cmd == "write-toml" {
            let raw = w.get_draft().to_string();
            match dialog::choose("Kazenlo.toml") {
                Ok(v) => {
                    if let Some(path) = v["path"].as_str() {
                        let _ = sender.send(Event::WriteToml(path.into(), raw));
                    }
                }
                Err(e) => w.set_message(e.into()),
            }
        } else if cmd == "save-workspace" || cmd == "restore-workspace" {
            let export = cmd == "save-workspace";
            match dialog::choose(if export {
                "Kazenlo.kzw"
            } else {
                "open-workspace"
            }) {
                Ok(v) => {
                    if let Some(path) = v["path"].as_str() {
                        let _ = sender.send(Event::Workspace(path.into(), export));
                    }
                }
                Err(e) => w.set_message(e.into()),
            }
        } else if cmd == "export-config" || cmd == "export-log" {
            let log = cmd == "export-log";
            match dialog::choose(if log {
                "Kazenlo-diagnostics.txt"
            } else {
                "Kazenlo.yaml"
            }) {
                Ok(v) => {
                    if let Some(path) = v["path"].as_str() {
                        let _ = sender.send(Event::Export(path.into(), log));
                    }
                }
                Err(e) => w.set_message(e.into()),
            }
        } else if cmd == "backup" {
            match dialog::choose("Kazenlo.kzb") {
                Ok(v) => {
                    if let Some(path) = v["path"].as_str() {
                        let _ = sender.send(Event::Backup(path.into()));
                    }
                }
                Err(e) => w.set_message(e.into()),
            }
        } else if cmd == "tool" && w.get_page() == 2 {
            match dialog::choose("open-desktop") {
                Ok(v) => {
                    if let Some(p) = v["path"].as_str() {
                        let _ = sender.send(Event::Open(PathBuf::from(p)));
                    }
                }
                Err(e) => w.set_message(e.into()),
            }
        } else if cmd == "hide" {
            if w.hide().is_ok() {
                w.set_entries(Default::default());
                w.set_nodes(Default::default());
                w.set_chart(Default::default());
                crate::flags::clear();
                let _ = sender.send(Event::Visible(false));
            }
        } else {
            if cmd == "manual-core" {
                use windows_sys::Win32::UI::WindowsAndMessaging::*;
                let message: Vec<_> =
                    "下载并校验最新的 Windows 正式内核？下次启动时切换，可在高级设置中关闭。\0"
                        .encode_utf16()
                        .collect();
                let title: Vec<_> = "Kazenlo · 内核更新\0".encode_utf16().collect();
                if unsafe {
                    MessageBoxW(
                        std::ptr::null_mut(),
                        message.as_ptr(),
                        title.as_ptr(),
                        MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2,
                    )
                } != IDYES
                {
                    return;
                }
            }
            if cmd == "tun" && !w.get_tun() && !confirm_tun() {
                w.set_busy(false);
                return;
            }
            if cmd == "tun" || cmd == "proxy" {
                w.set_status("切换中".into());
            }
            if cmd == "power" {
                w.set_status(
                    if w.get_running() {
                        "停止中"
                    } else {
                        "启动中"
                    }
                    .into(),
                );
            }
            let mut action = cmd.to_string();
            if w.get_editing()
                && !w.get_target_id().is_empty()
                && (cmd.starts_with("draft:") || cmd.starts_with("toml:"))
            {
                action = format!("replace:{}:{cmd}", w.get_target_id());
            }
            let _ = sender.send(Event::Action(action));
        }
    });
    let weak = w.as_weak();
    let sender = tx.clone();
    tray.on_restore(move || {
        if let Some(w) = weak.upgrade() {
            let _ = w.show();
            let _ = sender.send(Event::Visible(true));
        }
    });
    let closing = w.as_weak();
    tray.on_exit_app(move || {
        if !confirm_exit(closing.upgrade().is_some_and(|v| v.get_editing())) {
            return;
        }
        let _ = slint::quit_event_loop();
    });
    let on_close = w.as_weak();
    w.window().on_close_requested(move || {
        if !std::env::args_os().any(|a| a == "--exit-on-close")
            && std::env::var_os("KAZENLO_EXIT_ON_CLOSE").is_none()
            && let Some(w) = on_close.upgrade()
        {
            w.invoke_command("hide".into());
            return slint::CloseRequestResponse::KeepWindowShown;
        }
        if !confirm_exit(on_close.upgrade().is_some_and(|v| v.get_editing())) {
            return slint::CloseRequestResponse::KeepWindowShown;
        }
        let _ = slint::quit_event_loop();
        slint::CloseRequestResponse::HideWindow
    });
    let sender = tx.clone();
    let weak = w.as_weak();
    let worker = std::thread::spawn(move || app::run(weak, home, sender, rx));
    let result = if std::env::args_os().any(|s| s == "--silent") {
        let _ = tx.send(Event::Visible(false));
        slint::run_event_loop_until_quit()
    } else {
        w.show().and_then(|_| slint::run_event_loop_until_quit())
    };
    let _ = tx.send(Event::Quit);
    purity::shutdown();
    worker.join().map_err(|_| "后台任务异常退出")?;
    result.map_err(|e| e.to_string())
}
fn main() {
    if let Err(e) = run() {
        use windows_sys::Win32::UI::WindowsAndMessaging::*;
        let message: Vec<_> = e.encode_utf16().chain([0]).collect();
        let title: Vec<_> = "Kazenlo\0".encode_utf16().collect();
        unsafe {
            MessageBoxW(
                std::ptr::null_mut(),
                message.as_ptr(),
                title.as_ptr(),
                MB_OK | MB_ICONERROR,
            );
        }
    }
}

fn title_theme(light: bool) {
    use std::sync::atomic::{AtomicU8, Ordering};
    use windows_sys::Win32::UI::WindowsAndMessaging::*;
    #[link(name = "dwmapi")]
    unsafe extern "system" {
        fn DwmSetWindowAttribute(
            hwnd: *mut std::ffi::c_void,
            key: u32,
            v: *const i32,
            len: u32,
        ) -> i32;
    }
    static LAST: AtomicU8 = AtomicU8::new(2);
    if LAST.load(Ordering::Relaxed) == light as u8 {
        return;
    }
    let name: Vec<_> = "Kazenlo\0".encode_utf16().collect();
    unsafe {
        let mut h = std::ptr::null_mut();
        loop {
            h = FindWindowExW(std::ptr::null_mut(), h, std::ptr::null(), name.as_ptr());
            if h.is_null() {
                break;
            }
            let mut id = 0;
            GetWindowThreadProcessId(h, &mut id);
            if id == std::process::id() {
                let dark = (!light) as i32;
                if DwmSetWindowAttribute(h, 20, &dark, 4) >= 0 {
                    LAST.store(light as u8, Ordering::Relaxed)
                }
                break;
            }
        }
    }
}
