//! One on-demand WebView2 inspector. No system proxy or browser profile writes.
use std::sync::atomic::AtomicUsize;
use std::{
    path::PathBuf,
    sync::{
        atomic::{AtomicBool, Ordering},
        mpsc,
    },
};
use webview2_com::{Microsoft::Web::WebView2::Win32::*, *};
use windows::{
    Win32::{
        Foundation::*,
        System::{Com::*, LibraryLoader::GetModuleHandleW},
        UI::WindowsAndMessaging::*,
    },
    core::{HSTRING, Interface, PCWSTR, w},
};
static WEB_PRIVATE: AtomicUsize = AtomicUsize::new(0);
pub fn private_commit() -> usize {
    WEB_PRIVATE.load(Ordering::Relaxed)
}
// Query only this private WebView environment. Never enumerate unrelated Edge sessions.
fn sample_web(env: &ICoreWebView2Environment8) -> windows::core::Result<()> {
    use windows_sys::Win32::{
        Foundation::CloseHandle,
        System::{ProcessStatus::*, Threading::*},
    };
    unsafe {
        let list = env.GetProcessInfos()?;
        let mut count = 0;
        list.Count(&mut count)?;
        let mut bytes = 0usize;
        for i in 0..count {
            let mut pid = 0;
            if list
                .GetValueAtIndex(i)
                .and_then(|info| info.ProcessId(&mut pid))
                .is_err()
                || pid <= 0
            {
                continue;
            }
            let h = OpenProcess(
                PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_VM_READ,
                0,
                pid as u32,
            );
            if h.is_null() {
                continue;
            }
            let mut info = PROCESS_MEMORY_COUNTERS_EX::default();
            if K32GetProcessMemoryInfo(
                h,
                (&raw mut info).cast(),
                std::mem::size_of_val(&info) as u32,
            ) != 0
            {
                bytes = bytes.saturating_add(info.PrivateUsage)
            }
            CloseHandle(h);
        }
        WEB_PRIVATE.store(bytes, Ordering::Relaxed);
        Ok(())
    }
}
struct BusyGuard;
impl Drop for BusyGuard {
    fn drop(&mut self) {
        WEB_PRIVATE.store(0, Ordering::Relaxed);
        BUSY.store(false, Ordering::Release);
    }
}
pub fn clean_stale(home: &std::path::Path) {
    use std::os::windows::fs::MetadataExt;
    if let Ok(items) = std::fs::read_dir(home) {
        for item in items.flatten() {
            let name = item.file_name();
            if name
                .to_str()
                .and_then(|n| n.strip_prefix("inspector-"))
                .is_some_and(|id| id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit()))
                && item
                    .metadata()
                    .is_ok_and(|m| m.is_dir() && m.file_attributes() & 0x400 == 0)
            {
                let _ = std::fs::remove_dir_all(item.path());
            }
        }
    }
}
static BUSY: AtomicBool = AtomicBool::new(false);

static INSPECTOR_THREAD: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
static STOP: AtomicBool = AtomicBool::new(false);
static WORKER: std::sync::Mutex<Option<std::thread::JoinHandle<()>>> = std::sync::Mutex::new(None);
pub fn shutdown() {
    if let Ok(mut worker) = WORKER.lock() {
        STOP.store(true, Ordering::SeqCst);
        // Wake the private message pump immediately. Waiting for the next
        // one-second metrics tick makes browser shutdown unnecessarily slow.
        let id = INSPECTOR_THREAD.load(Ordering::SeqCst);
        if id != 0 {
            unsafe {
                let _ = PostThreadMessageW(id, WM_NULL, WPARAM(0), LPARAM(0));
            }
        }
        if let Some(handle) = worker.take() {
            let _ = handle.join();
        }
        STOP.store(false, Ordering::Release);
    }
}
fn private_folder(dir: &std::path::Path) -> std::io::Result<PathBuf> {
    let mut id = [0; 16];
    getrandom::fill(&mut id).map_err(|_| std::io::Error::other("random"))?;
    let path = dir.join(format!("inspector-{:032x}", u128::from_be_bytes(id)));
    std::fs::create_dir(&path)?;
    Ok(path)
}
pub fn open(
    dir: PathBuf,
    url: &'static str,
    proxy: Option<std::net::SocketAddr>,
    credential: Option<std::sync::Weak<str>>,
) -> std::result::Result<(), String> {
    if proxy.is_some_and(|p| !p.ip().is_loopback() || p.port() == 0) {
        return Err("检测仅支持本机代理入口".into());
    }
    let mut slot = WORKER.lock().map_err(|_| "检测线程不可用")?;
    if STOP.load(Ordering::Acquire) {
        return Err("正在退出".into());
    }
    BUSY.compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
        .map_err(|_| "请先关闭已有的检测窗口")?;
    let guard = BusyGuard;
    let path = private_folder(&dir).map_err(|_| {
        BUSY.store(false, Ordering::Release);
        "无法创建临时检测目录"
    })?;
    *slot = Some(std::thread::spawn(move || {
        let _guard = guard;
        let failed = show(path.clone(), url, proxy, credential).is_err();
        WEB_PRIVATE.store(0, Ordering::Relaxed);
        for _ in 0..50 {
            if std::fs::remove_dir_all(&path).is_ok() || !path.exists() {
                break;
            }
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
        if failed && !STOP.load(Ordering::Acquire) {
            let _ = slint::invoke_from_event_loop(|| unsafe {
                MessageBoxW(
                    None,
                    w!("无法打开内置检测，请检查 WebView2 运行时。"),
                    w!("Kazenlo"),
                    MB_OK | MB_ICONERROR,
                );
            });
        }
    }));
    Ok(())
}

thread_local! {static ACTIVE:std::cell::RefCell<Option<ICoreWebView2Controller>>=const{std::cell::RefCell::new(None)};}
unsafe extern "system" fn proc(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    unsafe {
        if msg == WM_SIZE {
            ACTIVE.with(|v| {
                if let Some(c) = v.borrow().clone() {
                    let hidden = wp.0 == SIZE_MINIMIZED as usize;
                    let _ = c.SetIsVisible(!hidden);
                    if let Ok(page) = c.CoreWebView2().and_then(|v| v.cast::<ICoreWebView2_19>()) {
                        let _ = page.SetMemoryUsageTargetLevel(if hidden {
                            COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_LOW
                        } else {
                            COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_NORMAL
                        });
                    }
                    let mut r = RECT::default();
                    if GetClientRect(hwnd, &mut r).is_ok() {
                        let _ = c.SetBounds(r);
                    }
                }
            });
        }
        if msg == WM_COMMAND {
            ACTIVE.with(|v| {
                if let Some(c) = v.borrow().clone()
                    && let Ok(web) = c.CoreWebView2()
                {
                    match wp.0 {
                        1 => {
                            let _ = web.GoBack();
                        }
                        2 => {
                            let _ = web.Reload();
                        }
                        10..=15 => {
                            if let Some((_, url)) = crate::app::tools::SITES.get(wp.0 - 10) {
                                let _ = web.Navigate(&HSTRING::from(*url));
                            }
                        }
                        _ => {}
                    }
                }
            });
        }
        if msg == WM_DESTROY {
            PostQuitMessage(0);
            return LRESULT(0);
        }
        DefWindowProcW(hwnd, msg, wp, lp)
    }
}
struct Cleanup(HWND);
impl Drop for Cleanup {
    fn drop(&mut self) {
        unsafe {
            if IsWindow(Some(self.0)).as_bool() {
                let _ = DestroyWindow(self.0);
            }
            CoUninitialize();
        }
    }
}
fn show(
    dir: PathBuf,
    url: &str,
    proxy: Option<std::net::SocketAddr>,
    credential: Option<std::sync::Weak<str>>,
) -> std::result::Result<(), Box<dyn std::error::Error>> {
    unsafe {
        CoInitializeEx(None, COINIT_APARTMENTTHREADED).ok()?;
        let mut cleanup = Cleanup(HWND::default());
        let module = HINSTANCE(GetModuleHandleW(None)?.0);
        let name = w!("Kazenlo.Purity");
        let wc = WNDCLASSW {
            lpfnWndProc: Some(proc),
            lpszClassName: name,
            hInstance: module,
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            ..Default::default()
        };
        RegisterClassW(&wc);
        let title = if proxy.is_some() {
            w!("Kazenlo · IP 纯度 · 本机代理")
        } else {
            w!("Kazenlo · IP 纯度 · 系统网络")
        };
        let hwnd = CreateWindowExW(
            Default::default(),
            name,
            title,
            WS_OVERLAPPEDWINDOW,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            940,
            720,
            None,
            None,
            Some(module),
            None,
        )?;
        cleanup.0 = hwnd;
        let menu = CreateMenu()?;
        AppendMenuW(menu, MF_STRING, 1, w!("后退"))?;
        AppendMenuW(menu, MF_STRING, 2, w!("重新检测"))?;
        let sites = CreatePopupMenu()?;
        for (i, (title, _)) in crate::app::tools::SITES.iter().enumerate() {
            AppendMenuW(sites, MF_STRING, 10 + i, &HSTRING::from(*title))?;
        }
        AppendMenuW(menu, MF_POPUP, sites.0 as usize, w!("检测站点"))?;
        SetMenu(hwnd, Some(menu))?;
        let opt = CoreWebView2EnvironmentOptions::default();
        let mut args = String::from(
            "--disable-background-networking --disk-cache-size=8388608 --disable-quic --force-webrtc-ip-handling-policy=disable_non_proxied_udp",
        );
        if let Some(p) = proxy {
            args.push_str(&format!(" --proxy-server=http://{p}"))
        }
        opt.set_additional_browser_arguments(args);
        let options: ICoreWebView2EnvironmentOptions = opt.into();
        let folder = HSTRING::from(dir.as_os_str());
        let (tx, rx) = mpsc::channel();
        CreateCoreWebView2EnvironmentCompletedHandler::wait_for_async_operation(
            Box::new(move |h| {
                CreateCoreWebView2EnvironmentWithOptions(PCWSTR::null(), &folder, &options, &h)
                    .map_err(Into::into)
            }),
            Box::new(move |e, v| {
                let _ = tx.send((e, v));
                Ok(())
            }),
        )?;
        let (e, v) = rx.recv()?;
        e?;
        let env = v.ok_or("environment")?;
        let monitor = env.cast::<ICoreWebView2Environment8>()?;
        let (tx, rx) = mpsc::channel();
        CreateCoreWebView2ControllerCompletedHandler::wait_for_async_operation(
            Box::new(move |h| {
                let env = env.cast::<ICoreWebView2Environment10>()?;
                let cfg = env.CreateCoreWebView2ControllerOptions()?;
                cfg.SetIsInPrivateModeEnabled(true)?;
                env.CreateCoreWebView2ControllerWithOptions(hwnd, &cfg, &h)
                    .map_err(Into::into)
            }),
            Box::new(move |e, v| {
                let _ = tx.send((e, v));
                Ok(())
            }),
        )?;
        let (e, v) = rx.recv()?;
        e?;
        let ctl = v.ok_or("controller")?;
        let view = ctl.CoreWebView2()?;
        let settings = view.Settings()?;
        settings.SetAreDevToolsEnabled(false)?;
        settings.SetIsWebMessageEnabled(false)?;
        settings.SetAreHostObjectsAllowed(false)?;
        settings.SetAreDefaultContextMenusEnabled(false)?;
        let mut token = 0;
        if let (Some(addr), Some(key)) = (proxy, credential.clone()) {
            view.cast::<ICoreWebView2_10>()?
                .add_BasicAuthenticationRequested(
                    &BasicAuthenticationRequestedEventHandler::create(Box::new(move |_, args| {
                        if let Some(a) = args {
                            let mut uri = windows::core::PWSTR::null();
                            let mut challenge = windows::core::PWSTR::null();
                            a.Uri(&mut uri)?;
                            let uri = take_pwstr(uri);
                            a.Challenge(&mut challenge)?;
                            let challenge = take_pwstr(challenge);
                            if proxy_challenge(&uri, &challenge, addr)
                                && let Some(value) = key.upgrade()
                                && let Some((user, password)) = value.split_once(':')
                            {
                                let response = a.Response()?;
                                response.SetUserName(&HSTRING::from(user))?;
                                response.SetPassword(&HSTRING::from(password))?;
                            } else {
                                a.SetCancel(true)?;
                            }
                        }
                        Ok(())
                    })),
                    &mut token,
                )?;
        }
        if let Ok(page) = view.cast::<ICoreWebView2_19>() {
            let _ = page.SetMemoryUsageTargetLevel(COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_LOW);
        }
        view.add_NewWindowRequested(
            &NewWindowRequestedEventHandler::create(Box::new(|_, a| {
                if let Some(a) = a {
                    a.SetHandled(true)?
                }
                Ok(())
            })),
            &mut token,
        )?;
        view.add_PermissionRequested(
            &PermissionRequestedEventHandler::create(Box::new(|_, a| {
                if let Some(a) = a {
                    a.SetState(COREWEBVIEW2_PERMISSION_STATE_DENY)?
                }
                Ok(())
            })),
            &mut token,
        )?;
        view.cast::<ICoreWebView2_4>()?.add_DownloadStarting(
            &DownloadStartingEventHandler::create(Box::new(|_, a| {
                if let Some(a) = a {
                    a.SetCancel(true)?
                }
                Ok(())
            })),
            &mut token,
        )?;
        view.add_NavigationStarting(
            &NavigationStartingEventHandler::create(Box::new(|_, a| {
                if let Some(a) = a {
                    let mut uri = windows::core::PWSTR::null();
                    a.Uri(&mut uri)?;
                    let dest = take_pwstr(uri);
                    if !dest.starts_with("https://") {
                        a.SetCancel(true)?
                    }
                }
                Ok(())
            })),
            &mut token,
        )?;
        let resize = || -> windows::core::Result<()> {
            let mut r = RECT::default();
            GetClientRect(hwnd, &mut r)?;
            ctl.SetBounds(r)
        };
        resize()?;
        ctl.SetIsVisible(true)?;
        view.Navigate(&HSTRING::from(url))?;
        ACTIVE.with(|v| v.replace(Some(ctl.clone())));
        let _ = ShowWindow(hwnd, SW_SHOW);
        let mut msg = MSG::default();
        SetTimer(Some(hwnd), 73, 1000, None);
        INSPECTOR_THREAD.store(
            windows_sys::Win32::System::Threading::GetCurrentThreadId(),
            Ordering::SeqCst,
        );
        if STOP.load(Ordering::SeqCst) {
            let _ = PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0));
        }
        while GetMessageW(&mut msg, None, 0, 0).0 > 0 {
            if msg.message == WM_NULL && STOP.load(Ordering::Acquire) {
                let _ = PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0));
                continue;
            }
            if msg.message == WM_TIMER && msg.hwnd == hwnd && msg.wParam.0 == 73 {
                if STOP.load(Ordering::Acquire)
                    || credential.as_ref().is_some_and(|k| k.upgrade().is_none())
                {
                    let _ = PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0));
                }
                let _ = sample_web(&monitor);
                continue;
            }
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        INSPECTOR_THREAD.store(0, Ordering::SeqCst);
        ACTIVE.with(|v| v.replace(None));
        WEB_PRIVATE.store(0, Ordering::Relaxed);
        ctl.Close()?;
        Ok(())
    }
}

fn proxy_challenge(uri: &str, challenge: &str, addr: std::net::SocketAddr) -> bool {
    addr.ip().is_loopback()
        && addr.port() != 0
        && challenge.eq_ignore_ascii_case("Basic realm=\"AvenRoute\"")
        && (uri == format!("http://{addr}/") || uri == format!("http://{addr}"))
}
#[test]
fn rejects_origin_challenge() {
    let a = "127.0.0.1:7890".parse().unwrap();
    for uri in [
        "https://example.invalid/",
        "http://127.0.0.1:7891/",
        "http://127.0.0.1:7890/path",
        "http://127.0.0.1:7890@example.invalid/",
    ] {
        assert!(!proxy_challenge(uri, "Basic realm=\"AvenRoute\"", a));
    }
}
#[test]
fn embedded_loopback_proxy() {
    for auth in [false, true] {
        loopback_view(auth)
    }
}
#[cfg(test)]
fn loopback_view(auth: bool) {
    use std::{
        io::{Read, Write},
        net::TcpListener,
        time::{Duration, Instant},
    };
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = l.local_addr().unwrap();
    l.set_nonblocking(true).unwrap();
    let pid = std::process::id();
    let dir = std::env::temp_dir().join(format!("kz-view-{}-{}", pid, addr.port()));
    let worker = std::thread::spawn(move || {
        let now = Instant::now();
        let mut seen = false;
        loop {
            if let Ok((mut stream, _)) = l.accept() {
                let _ = stream.set_read_timeout(Some(Duration::from_secs(1)));
                let mut data = [0; 2048];
                let count = stream.read(&mut data).unwrap_or(0);
                let authenticated = String::from_utf8_lossy(&data[..count])
                    .lines()
                    .any(|l| l.eq_ignore_ascii_case("Proxy-Authorization: Basic ZGVtbzphOmI="));
                if auth && !authenticated {
                    let _=stream.write_all(b"HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"AvenRoute\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                } else {
                    seen |= data[..count].starts_with(b"CONNECT probe.invalid:443 ")
                        && authenticated == auth;
                    let _ = stream.write_all(
                        b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n",
                    );
                }
            }
            if seen || now.elapsed() > Duration::from_secs(18) {
                unsafe {
                    let mut after = None;
                    while let Ok(hwnd) =
                        FindWindowExW(None, after, w!("Kazenlo.Purity"), PCWSTR::null())
                    {
                        let mut owner = 0;
                        GetWindowThreadProcessId(hwnd, Some(&mut owner));
                        if owner == pid {
                            PostMessageW(Some(hwnd), WM_CLOSE, WPARAM(0), LPARAM(0)).unwrap();
                            return seen;
                        }
                        after = Some(hwnd)
                    }
                }
                if now.elapsed() > Duration::from_secs(20) {
                    return false;
                }
            }
            std::thread::sleep(Duration::from_millis(20));
        }
    });
    let key = std::sync::Arc::<str>::from("demo:a:b");
    let result = show(
        dir.clone(),
        "https://probe.invalid/",
        Some(addr),
        auth.then(|| std::sync::Arc::downgrade(&key)),
    );
    assert!(
        worker.join().unwrap(),
        "WebView2 did not reach isolated proxy"
    );
    result.unwrap();
    for _ in 0..20 {
        if std::fs::remove_dir_all(&dir).is_ok() {
            break;
        }
        std::thread::sleep(Duration::from_millis(150));
    }
}
