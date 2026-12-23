use std::io::{Read, Write};
use std::mem::MaybeUninit;
use std::net::TcpStream;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use serde_json::json;

use crate::Result;

pub fn exec(command: &[&str]) -> Result<()> {
    let start = Instant::now();
    let mut child = Command::new(command[0]).args(&command[1..]).stdout(Stdio::piped()).spawn()?;
    let mut stdout = String::new();
    child.stdout.take().ok_or("no stdout")?.read_to_string(&mut stdout)?;
    let (status, usage) = wait4(&child)?;
    let wall = start.elapsed();
    if status != 0 {
        return Err(format!("{command:?} ended with wait status {status}").into());
    }
    let ms = |t: libc::timeval| t.tv_sec as f64 * 1e3 + t.tv_usec as f64 / 1e3;
    let result = json!({
        "wallMs": wall.as_secs_f64() * 1e3,
        "userMs": ms(usage.ru_utime),
        "sysMs": ms(usage.ru_stime),
        "maxRssKb": usage.ru_maxrss,
        "stdout": stdout,
    });
    println!("{result}");
    Ok(())
}

fn wait4(child: &Child) -> Result<(libc::c_int, libc::rusage)> {
    let mut status = 0;
    let mut usage = MaybeUninit::<libc::rusage>::uninit();
    // SAFETY: both pointers are valid for writes, and `usage` is only read after wait4 has filled it in.
    let usage = unsafe {
        if libc::wait4(child.id() as libc::pid_t, &raw mut status, 0, usage.as_mut_ptr()) < 0 {
            return Err(std::io::Error::last_os_error().into());
        }
        usage.assume_init()
    };
    Ok((status, usage))
}

pub fn cold_start(runs: u32, command: &[&str]) -> Result<()> {
    let port: u16 = std::env::var("PORT")?.parse()?;
    let mut ready_ms = Vec::new();
    for _ in 0..runs {
        let start = Instant::now();
        let mut child = Command::new(command[0]).args(&command[1..]).stdout(Stdio::null()).spawn()?;
        while !is_healthy(port) {
            if start.elapsed() > Duration::from_secs(20) {
                child.kill()?;
                return Err(format!("{command:?} is not healthy after 20 s").into());
            }
            std::thread::sleep(Duration::from_micros(200));
        }
        ready_ms.push(start.elapsed().as_secs_f64() * 1e3);
        child.kill()?;
        child.wait()?;
    }
    println!("{}", json!({ "readyMs": ready_ms }));
    Ok(())
}

fn is_healthy(port: u16) -> bool {
    let answer = || -> std::io::Result<bool> {
        let mut stream = TcpStream::connect(("127.0.0.1", port))?;
        stream.set_read_timeout(Some(Duration::from_secs(1)))?;
        stream.write_all(b"GET /healthz HTTP/1.1\r\nhost: localhost\r\n\r\n")?;
        let mut head = [0; 12];
        stream.read_exact(&mut head)?;
        Ok(&head == b"HTTP/1.1 200")
    };
    answer().unwrap_or(false)
}
