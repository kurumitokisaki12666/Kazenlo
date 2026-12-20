use std::ffi::c_void;
use std::io;
use std::ptr::{null, null_mut};
use url::Url;
use windows_sys::Win32::Networking::WinHttp::*;

struct Handle(*mut c_void);

impl Handle {
    fn new(handle: *mut c_void) -> io::Result<Self> {
        if handle.is_null() {
            Err(io::Error::last_os_error())
        } else {
            Ok(Self(handle))
        }
    }

    fn set(&self, option: u32, value: u32) -> io::Result<()> {
        win_ok(unsafe { WinHttpSetOption(self.0, option, (&value as *const u32).cast(), 4) })
    }
}

impl Drop for Handle {
    fn drop(&mut self) {
        unsafe { WinHttpCloseHandle(self.0) };
    }
}

pub struct Response {
    pub code: u32,
    pub location: Option<String>,
    pub body: Vec<u8>,
}

impl Response {
    pub fn ok(self) -> io::Result<Vec<u8>> {
        if self.code == 200 {
            return Ok(self.body);
        }
        Err(io::Error::other(format!("HTTP {}", self.code)))
    }
}

fn win_ok(status: i32) -> io::Result<()> {
    if status == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

pub fn get(url: &str, redirects: bool, limit: usize) -> io::Result<Response> {
    get_with_ua(url, "Kazenlo/0.0.2", redirects, limit, true,None,None)
}

pub fn fetch_subscription(url: &str, limit: usize) -> io::Result<Response> {
    // Mihomo-compatible User-Agent so subscription endpoints return Clash/Mihomo YAML directly
    get_with_ua(url, "clash-verge/v2.0.0 Kazenlo/0.0.2", true, limit, false,None,None)
}

fn get_with_ua(
    raw_url: &str,
    user_agent: &str,
    redirects: bool,
    limit: usize,
    require_https: bool,
    probe:Option<(std::net::SocketAddr,bool)>,
    mut progress:Option<&mut dyn FnMut(usize)->bool>,
) -> io::Result<Response> {
    let parsed = Url::parse(raw_url.trim())
        .map_err(|e| io::Error::other(format!("无效 URL：{e}")))?;
    let is_https = match parsed.scheme() {
        "https" => true,
        "http" if !require_https => false,
        _ => return Err(io::Error::other("地址必须使用 HTTPS 或 HTTP。")),
    };
    let host = parsed
        .host_str()
        .ok_or_else(|| io::Error::other("URL 缺少主机名。"))?;
    let port = parsed.port_or_known_default().unwrap_or(if is_https { 443 } else { 80 });
    let mut resource = parsed.path().to_owned();
    if resource.is_empty() {
        resource.push('/');
    }
    if let Some(q) = parsed.query() {
        resource.push('?');
        resource.push_str(q);
    }

    let proxy=probe.filter(|(addr,_)|addr.port()!=0).map(|(addr,_)|wide(&addr.to_string()));
    let session = Handle::new(unsafe {
        WinHttpOpen(
            wide(user_agent).as_ptr(),
            if proxy.is_some(){WINHTTP_ACCESS_TYPE_NAMED_PROXY}else{WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY},
            proxy.as_ref().map_or(null(),|p|p.as_ptr()),
            null(),
            0,
        )
    })?;
    if is_https {
        let _ = session.set(
            WINHTTP_OPTION_SECURE_PROTOCOLS,
            WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_2 | WINHTTP_FLAG_SECURE_PROTOCOL_TLS1_3,
        );
    }
    if progress.is_some() {
        win_ok(unsafe { WinHttpSetTimeouts(session.0, 3000, 4000, 4000, 4000) })?;
    } else {
        win_ok(unsafe { WinHttpSetTimeouts(session.0, 8_000, 10_000, 10_000, 25_000) })?;
    }
    let connection =
        Handle::new(unsafe { WinHttpConnect(session.0, wide(host).as_ptr(), port, 0) })?;
    let flags = if is_https { WINHTTP_FLAG_SECURE } else { 0 };
    let request = Handle::new(unsafe {
        WinHttpOpenRequest(
            connection.0,
            wide("GET").as_ptr(),
            wide(&resource).as_ptr(),
            null(),
            null(),
            null(),
            flags,
        )
    })?;
    request.set(
        WINHTTP_OPTION_REDIRECT_POLICY,
        if redirects {
            if is_https {
                WINHTTP_OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP
            } else {
                WINHTTP_OPTION_REDIRECT_POLICY_ALWAYS
            }
        } else {
            WINHTTP_OPTION_REDIRECT_POLICY_NEVER
        },
    )?;
    win_ok(unsafe { WinHttpSendRequest(request.0, null(), 0, null(), 0, 0, 0) })?;
    win_ok(unsafe { WinHttpReceiveResponse(request.0, null_mut()) })?;
    let mut code = 0u32;
    let mut code_size = 4;
    win_ok(unsafe {
        WinHttpQueryHeaders(
            request.0,
            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            null(),
            (&mut code as *mut u32).cast(),
            &mut code_size,
            null_mut(),
        )
    })?;
    let mut received=0usize;
    let mut response = Response {
        code,
        location: None,
        body: Vec::new(),
    };
    if (300..400).contains(&code) {
        let mut value = [0u16; 2048];
        let mut size = (value.len() * 2) as u32;
        if unsafe {
            WinHttpQueryHeaders(
                request.0,
                WINHTTP_QUERY_LOCATION,
                null(),
                value.as_mut_ptr().cast(),
                &mut size,
                null_mut(),
            )
        } != 0
        {
            response.location = Some(String::from_utf16_lossy(&value[..(size / 2) as usize]));
        }
    } else if code == 200 && limit > 0 {
        let mut chunk = [0u8; 16_384];
        loop {
            let mut read = 0u32;
            win_ok(unsafe {
                WinHttpReadData(
                    request.0,
                    chunk.as_mut_ptr().cast(),
                    chunk.len() as u32,
                    &mut read,
                )
            })?;
            if read == 0 {
                break;
            }
            received+=read as usize;
            if progress.as_mut().is_some_and(|cb|!cb(read as usize)){break}
            if received > limit {
                return Err(io::Error::other("响应内容超出大小限制。"));
            }
            if !matches!(probe,Some((_,true))){response.body.extend_from_slice(&chunk[..read as usize]);}
        }
    }
    if matches!(probe,Some((_,true))){response.body=received.to_le_bytes().to_vec();}
    Ok(response)
}
#[allow(dead_code)]
pub fn measure(url:&str,port:u16,limit:usize,count_only:bool)->io::Result<Response>{
    get_with_ua(url,"Kazenlo Windows",false,limit,false,Some((std::net::SocketAddr::from(([127,0,0,1],port)),count_only)),None)
}

#[allow(dead_code)]
pub fn probe(url:&str,endpoint:std::net::SocketAddr,limit:usize,progress:Option<&mut dyn FnMut(usize)->bool>)->io::Result<Response>{
    if !endpoint.ip().is_loopback(){return Err(io::Error::other("需要本机入口"))}
    get_with_ua(url,"Kazenlo Windows",false,limit,false,Some((endpoint,progress.is_some())),progress)
}
