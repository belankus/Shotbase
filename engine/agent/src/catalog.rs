//! Per-profile icon metadata. No executable paths, image data or window history.
use anyhow::{Result, ensure};
use rusqlite::{Connection, params};
use serde_json::{Value, json};
use std::path::Path;

fn field<'a>(value: &'a Value, key: &str, max: usize) -> Result<&'a str> {
    let text = value[key].as_str().unwrap_or_default();
    ensure!(
        text.len() <= max && !text.chars().any(char::is_control) && !text.contains(['/', '\\']),
        "Invalid catalog field"
    );
    Ok(text)
}

pub fn request(home: &Path, method: &str, args: &Value) -> Result<Value> {
    let mut db = Connection::open(home.join("catalog.db"))?;
    db.execute_batch("PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS apps(
            id TEXT PRIMARY KEY COLLATE NOCASE, name TEXT NOT NULL, exe TEXT NOT NULL, installed INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS mappings(
            label TEXT PRIMARY KEY COLLATE NOCASE, id TEXT NOT NULL REFERENCES apps(id) ON DELETE CASCADE);")?;
    match method {
        "catalog.sync" => {
            let rows = args["apps"]
                .as_array()
                .ok_or_else(|| anyhow::anyhow!("Missing apps"))?;
            ensure!(!rows.is_empty(), "Empty catalog");
            let tx = db.transaction()?;
            tx.execute_batch("CREATE TEMP TABLE current_ids(id TEXT PRIMARY KEY COLLATE NOCASE); CREATE TEMP TABLE keep(id TEXT PRIMARY KEY COLLATE NOCASE);")?;
            if let Some(keep) = args["keep"].as_array() {
                for id in keep.iter().filter_map(Value::as_str) {
                    tx.execute("INSERT OR IGNORE INTO keep VALUES(?1)", [id])?;
                }
            }
            {
                let mut upsert = tx.prepare(
                    "INSERT INTO apps VALUES(?1,?2,?3,1) ON CONFLICT(id)
                    DO UPDATE SET name=excluded.name,exe=excluded.exe,installed=1
                    WHERE name<>excluded.name OR exe<>excluded.exe OR installed=0",
                )?;
                for row in rows {
                    let id = field(row, "id", 1024)?;
                    let name = field(row, "name", 512)?;
                    let exe = field(row, "exe", 512)?;
                    ensure!(!id.is_empty() && !name.is_empty(), "Missing app identity");
                    upsert.execute(params![id, name, exe])?;
                    tx.execute("INSERT OR IGNORE INTO current_ids VALUES(?1)", [id])?;
                }
            }
            tx.execute_batch(
                "UPDATE apps SET installed=0 WHERE installed=1 AND id NOT IN (SELECT id FROM current_ids);
                DELETE FROM apps WHERE installed=0 AND id NOT IN (SELECT id FROM keep)
                AND id NOT IN (SELECT id FROM mappings);",
            )?;
            tx.commit()?;
        }
        "catalog.map" => {
            let label = args["label"].as_str().unwrap_or_default().trim();
            ensure!(
                !label.is_empty()
                    && label.chars().count() <= 80
                    && !label.chars().any(char::is_control)
                    && !label.eq_ignore_ascii_case("unknown")
                    && !label.eq_ignore_ascii_case("all apps"),
                "Invalid label"
            );
            let id = args["id"]
                .as_str()
                .ok_or_else(|| anyhow::anyhow!("Missing identity"))?;
            if id.is_empty() {
                db.execute("DELETE FROM mappings WHERE label=?1", [label])?;
            } else {
                db.execute("INSERT INTO mappings VALUES(?1,?2) ON CONFLICT(label) DO UPDATE SET id=excluded.id",params![label,id])?;
            }
        }
        "catalog.get" => {}
        _ => anyhow::bail!("Unknown catalog action"),
    }
    let apps = db
        .prepare("SELECT id,name,exe,installed FROM apps ORDER BY name COLLATE NOCASE,id")?
        .query_map([], |r| {
            Ok(
                json!({"id":r.get::<_,String>(0)?,"name":r.get::<_,String>(1)?,
            "exe":r.get::<_,String>(2)?,"installed":r.get::<_,bool>(3)?}),
            )
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    let mappings = db
        .prepare("SELECT label,id FROM mappings")?
        .query_map([], |r| {
            Ok(json!({"label":r.get::<_,String>(0)?,"id":r.get::<_,String>(1)?}))
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(json!({"apps":apps,"mappings":mappings}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lifetime_validation_and_manual_mapping() -> Result<()> {
        let home = std::env::temp_dir().join(format!("shotbase-catalog-{}", std::process::id()));
        std::fs::create_dir(&home)?;
        let run = |method, args| request(&home, method, &args);
        let sync = |apps, keep| run("catalog.sync", json!({"apps":apps,"keep":keep}));
        let a = json!({"id":"Editor.App","name":"Editor","exe":"edit.exe"});
        let b = json!({"id":"Foo!App","name":"Packaged"});
        sync(json!([a, b]), json!([]))?;
        assert!(sync(json!([]), json!([])).is_err());
        assert!(sync(json!([{"name":"Bad","id":"C:\\private\\a.exe"}]), json!([])).is_err());
        assert_eq!(
            run("catalog.get", Value::Null)?["apps"]
                .as_array()
                .unwrap()
                .len(),
            2
        );
        assert!(run("catalog.map", json!({"label":"A","id":"missing"})).is_err());
        run("catalog.map", json!({"label":"A","id":"Editor.App"}))?;
        let state = sync(json!([b]), json!([]))?;
        assert_eq!(state["apps"][0]["installed"], false);
        assert_eq!(state["mappings"][0]["id"], "Editor.App");
        run("catalog.map", json!({"label":"A","id":""}))?;
        assert_eq!(
            sync(json!([b]), json!(["Editor.App"]))?["apps"][0]["installed"],
            false
        );
        assert_eq!(
            sync(json!([b]), json!([]))?["apps"]
                .as_array()
                .unwrap()
                .len(),
            1
        );
        std::fs::remove_file(home.join("catalog.db"))?;
        std::fs::remove_dir(home)?;
        Ok(())
    }
}
