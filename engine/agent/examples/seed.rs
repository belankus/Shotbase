//! Pre-index deterministic test libraries. Never seed an existing directory.
use anyhow::{Result, ensure};
use rusqlite::{Connection, params};
use std::{env, fs, os::windows::fs::MetadataExt, path::PathBuf};
fn main() -> Result<()> {
    let home = PathBuf::from(env::args().nth(1).expect("new test folder"));
    let count: i32 = env::args().nth(2).expect("size").parse()?;
    ensure!(home.is_absolute() && (1..=100000).contains(&count));
    fs::create_dir(&home)?;
    let inbox = home.join("Inbox");
    let cache = home.join("cache");
    fs::create_dir(&inbox)?;
    fs::create_dir(&cache)?;
    let mut db = Connection::open(home.join("library.db"))?;
    for sql in [
        include_str!("../schema.sql"),
        include_str!("../migrate2.sql"),
        include_str!("../migrate3.sql"),
        include_str!("../migrate4.sql"),
        include_str!("../migrate5.sql"),
    ] {
        db.execute_batch(sql)?;
    }
    let tx = db.transaction()?;
    tx.execute("UPDATE roots SET path=?1", [inbox.to_string_lossy()])?;
    let png = include_bytes!("../../../tests/fixtures/Alpine.png");
    let thumb = image::load_from_memory(png)?.thumbnail(480, 480);
    let mut source = PathBuf::new();
    let mut preview = PathBuf::new();
    let mut stamp = String::new();
    {
        let mut insert = tx.prepare("INSERT INTO shots(id,root,path,stamp) VALUES(?1,1,?2,?3)")?;
        for i in 1..=count {
            let path = inbox.join(format!("Shot-{i:06}.png"));
            let cached = cache.join(format!("{i}.png"));
            if i % 500 == 1 {
                fs::write(&path, png)?;
                thumb.save(&cached)?;
                source = path.clone();
                preview = cached;
                let m = fs::metadata(&source)?;
                stamp = format!("{}:{}:{}", m.creation_time(), m.last_write_time(), m.len());
            } else {
                fs::hard_link(&source, &path)?;
                fs::hard_link(&preview, cached)?;
            }
            insert.execute(params![i, path.to_string_lossy(), stamp])?;
        }
    }
    tx.commit()?;
    println!("Seeded {count} entries");
    Ok(())
}
