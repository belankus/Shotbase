mod catalog;
mod context;
mod pipe;
mod tray;
use anyhow::Result;
mod library;
mod monitor;
#[cfg(feature = "ocr")]
mod ocr;
use std::{
    env, fs,
    io::{BufRead, BufReader, Read, Write},
};

fn main() -> Result<()> {
    let home = env::current_dir()?;
    let name = env::args().nth(1).expect("pipe name");
    let server = pipe::create(&name)?;
    monitor::start(&home)?;
    if env::args().nth(2).as_deref() == Some("--tray") {
        monitor::rescan();
    }
    std::thread::spawn(move || {
        if let Err(error) = serve(server) {
            eprintln!("{error}");
            std::process::exit(1);
        }
    });
    tray::run(name)
}

fn serve(mut server: fs::File) -> Result<()> {
    loop {
        pipe::connect(&server)?;
        let mut line = String::new();
        if BufReader::new((&server).take(1048576))
            .read_line(&mut line)
            .is_ok()
        {
            let mut request: serde_json::Value = serde_json::from_str(&line).unwrap_or_default();
            if request["method"] == "capture.prepare" || request["method"] == "capture.open" {
                request["client_pid"] = pipe::client_pid(&server).into();
            }
            let response = monitor::reply(request);
            let _ = writeln!(server, "{response}");
        }
        pipe::finish(&server);
    }
}

#[cfg(test)]
mod tests;
