mod pipe;
mod tray;
use anyhow::Result;
use rusqlite::Connection;
use serde_json::{Value, json};
use std::{
    env, fs,
    io::{BufRead, BufReader, Read, Write},
    path::Path,
};

static SCAN: std::sync::Mutex<()> = std::sync::Mutex::new(());

fn index(home: &Path) -> Result<Value> {
    let _guard = SCAN
        .lock()
        .map_err(|_| anyhow::anyhow!("scan unavailable"))?;
    let inbox = home.join("Inbox");
    let cache = home.join("cache");
    fs::create_dir_all(&inbox)?;
    fs::create_dir_all(&cache)?;
    let mut db = Connection::open(home.join("library.db"))?;
    if db.pragma_query_value(None, "user_version", |r| r.get::<_, i32>(0))? == 0 {
        db.execute_batch(include_str!("../schema.sql"))?;
    }
    let tx = db.transaction()?;
    tx.execute("UPDATE shots SET present=0", [])?;
    let mut errors = vec![];
    for entry in fs::read_dir(inbox)? {
        let entry = entry?;
        if !entry.file_type()?.is_file() {
            continue;
        }
        let path = entry.path();
        let name = entry.file_name().to_string_lossy().into_owned();
        let ext = path
            .extension()
            .unwrap_or_default()
            .to_string_lossy()
            .to_ascii_lowercase();
        if !matches!(ext.as_str(), "png" | "jpg" | "jpeg") {
            continue;
        }
        let mut reader = image::ImageReader::open(&path)?;
        let mut limits = image::Limits::default();
        limits.max_image_width = Some(16384);
        limits.max_image_height = Some(16384);
        reader.limits(limits);
        let Ok(img) = reader.decode() else {
            errors.push(name);
            continue;
        };
        let id:i64=tx.query_row("INSERT INTO shots(name,present) VALUES(?1,1) ON CONFLICT(name) DO UPDATE SET present=1 RETURNING id",[name],|r|r.get(0))?;
        img.thumbnail(480, 480)
            .save(cache.join(format!("{id}.png")))?;
    }
    tx.commit()?;
    let mut stmt = db.prepare("SELECT id,name FROM shots WHERE present=1 ORDER BY id DESC")?;
    let items = stmt
        .query_map([], |row| {
            let id: i64 = row.get(0)?;
            Ok(json!({"id":id,"name":row.get::<_,String>(1)?,"thumbnail":format!("{id}.png")}))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(json!({"items":items,"failed":errors}))
}

fn reply(home: &Path, req: Value) -> Value {
    let id = &req["id"];
    if req["v"] != 1 || req["method"] != "shots.list" {
        return json!({"id":id,"error":{"code":"INVALID_REQUEST"}});
    }
    match index(home) {
        Ok(data) => json!({"v":1,"id":id,"result":data}),
        Err(e) => {
            eprintln!("{e}");
            json!({"id":id,"error":{"code":"INDEX_FAILED"}})
        }
    }
}

fn main() -> Result<()> {
    let home = env::current_dir()?;
    let name = env::args().nth(1).expect("pipe name");
    let server = pipe::create(&name)?;
    std::thread::spawn(move || {
        if let Err(error) = serve(server, &home) {
            eprintln!("{error}");
            std::process::exit(1);
        }
    });
    tray::run(name)
}

fn serve(mut server: fs::File, home: &Path) -> Result<()> {
    loop {
        pipe::connect(&server)?;
        let mut line = String::new();
        if BufReader::new((&server).take(1048576))
            .read_line(&mut line)
            .is_ok()
        {
            let response = reply(home, serde_json::from_str(&line).unwrap_or_default());
            let _ = writeln!(server, "{response}");
        }
        pipe::finish(&server);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn protocol_and_reopen() -> Result<()> {
        let dir = env::temp_dir().join(format!("shotbase-contract-{}", std::process::id()));
        fs::create_dir(&dir)?;
        fs::create_dir(dir.join("Inbox"))?;
        fs::copy(
            "../../tests/fixtures/Alpine.png",
            dir.join("Inbox/Alpine.png"),
        )?;
        let mut lines = include_str!("../../../shared/protocol/list.jsonl").lines();
        let request: Value = serde_json::from_str(lines.next().unwrap())?;
        let expected: Value = serde_json::from_str(lines.next().unwrap())?;
        for _ in 0..2 {
            assert_eq!(reply(&dir, request.clone()), expected);
            assert_eq!(
                image::image_dimensions(dir.join("cache/1.png"))?,
                (480, 270)
            );
        }
        fs::remove_dir_all(dir)?;
        Ok(())
    }
}
