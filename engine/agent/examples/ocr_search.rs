use anyhow::{Result, ensure};
use rusqlite::{Connection, params};
use serde_json::{Value, json};
use std::time::Instant;

fn main() -> Result<()> {
    let input = std::fs::read_to_string(std::env::args().nth(1).expect("pass OCR JSONL path"))?;
    let mut texts = Vec::new();
    for line in input.trim_start_matches('\u{feff}').lines() {
        let row: Value = serde_json::from_str(line)?;
        if let Some(text) = row["text"].as_str() {
            ensure!(!text.is_empty(), "empty OCR output");
            texts.push(text.to_owned());
        }
    }
    ensure!(!texts.is_empty(), "missing OCR rows");
    let mut db = if let Some(path) = std::env::args().nth(2) {
        std::fs::File::create_new(&path)?;
        Connection::open(path)?
    } else {
        Connection::open_in_memory()?
    };
    db.execute_batch("CREATE VIRTUAL TABLE pages USING fts5(body)")?;
    let start = Instant::now();
    let tx = db.transaction()?;
    {
        let mut insert = tx.prepare("INSERT INTO pages(body) VALUES(?1)")?;
        for i in 0..10000 {
            insert.execute(params![format!("{} doc{i}", texts[i % texts.len()])])?;
        }
    }
    tx.commit()?;
    let build_ms = start.elapsed().as_millis();
    let bytes: i64 = db.query_row(
        "SELECT page_count*page_size FROM pragma_page_count,pragma_page_size",
        [],
        |r| r.get(0),
    )?;
    for term in ["screenshots", "tangkapan", "doc9999", "shotbase"] {
        let mut query =
            db.prepare("SELECT rowid FROM pages WHERE pages MATCH ?1 ORDER BY rank LIMIT 50")?;
        let mut times = Vec::new();
        for _ in 0..50 {
            let t = Instant::now();
            let rows = query
                .query_map([term], |r| r.get::<_, i64>(0))?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            times.push(t.elapsed().as_micros());
            ensure!(!rows.is_empty(), "no hit for {term}");
        }
        times.sort_unstable();
        println!(
            "{}",
            json!({"term":term,"buildMs":build_ms,"bytes":bytes,"p50us":times[24],"p95us":times[47]})
        );
    }
    Ok(())
}
