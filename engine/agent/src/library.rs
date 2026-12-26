use anyhow::{Result, ensure};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};
use std::{
    collections::HashSet,
    fs, io,
    os::windows::{fs::MetadataExt, io::AsRawHandle},
    path::{Path, PathBuf},
    thread,
    time::Duration,
};
use windows_sys::Win32::Storage::FileSystem::{
    BY_HANDLE_FILE_INFORMATION, FILE_ATTRIBUTE_REPARSE_POINT, GetFileInformationByHandle,
};

pub struct Library {
    pub db: Connection,
    pub cache: PathBuf,
    #[cfg(feature = "ocr")]
    pub modified: std::sync::Arc<std::sync::Mutex<HashSet<PathBuf>>>,
}

pub(crate) fn key(path: &Path) -> PathBuf {
    PathBuf::from(path.to_string_lossy().to_lowercase())
}
fn overlaps(a: &Path, b: &Path) -> bool {
    let (a, b) = (key(a), key(b));
    a.starts_with(&b) || b.starts_with(&a)
}
pub fn plain_dir(path: &Path) -> bool {
    fs::symlink_metadata(path)
        .is_ok_and(|m| m.is_dir() && m.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0)
}
fn strings(db: &Connection, sql: &str) -> Result<Vec<PathBuf>> {
    Ok(db
        .prepare(sql)?
        .query_map([], |r| r.get::<_, String>(0).map(PathBuf::from))?
        .collect::<rusqlite::Result<_>>()?)
}
impl Library {
    pub fn open(home: &Path, profile_inbox: bool) -> Result<Self> {
        let cache = home.join("cache");
        fs::create_dir_all(&cache)?;
        ensure!(plain_dir(&cache), "Unsafe cache folder");
        let mut db = Connection::open(home.join("library.db"))?;
        db.pragma_update(None, "foreign_keys", true)?;
        let version = db.pragma_query_value(None, "user_version", |r| r.get::<_, i32>(0))?;
        ensure!(
            version <= if cfg!(feature = "ocr") { 8 } else { 6 },
            "Newer database version"
        );
        if version == 0 {
            db.execute_batch(include_str!("../schema.sql"))?;
        }
        if version < 2 {
            if version == 1 {
                let backup = home.join("library.v1.backup.db");
                if !backup.exists() {
                    db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
                }
            }
            let inbox = home.join("Inbox");
            let keep_inbox = version == 1 || profile_inbox || inbox.is_dir();
            if keep_inbox {
                fs::create_dir_all(&inbox)?;
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate2.sql"))?;
            if keep_inbox {
                tx.execute("UPDATE roots SET path=?1", [inbox.to_string_lossy()])?;
                tx.execute(
                    "UPDATE shots SET path=?1||path",
                    [format!("{}\\", home.display())],
                )?;
            } else {
                tx.execute("DELETE FROM roots WHERE path='Inbox'", [])?;
            }
            tx.commit()?;
        }
        if version < 3 {
            if version == 2 {
                let backup = home.join("library.v2.backup.db");
                if !backup.exists() {
                    db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
                }
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate3.sql"))?;
            tx.commit()?;
        }
        if version < 4 {
            if version == 3 {
                let backup = home.join("library.v3.backup.db");
                if !backup.exists() {
                    db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
                }
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate4.sql"))?;
            if version == 0 {
                tx.execute("UPDATE settings SET context_enabled=1", [])?;
            }
            tx.commit()?;
        }
        if version < 5 {
            if version == 4 {
                let backup = home.join("library.v4.backup.db");
                if !backup.exists() {
                    db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
                }
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate5.sql"))?;
            tx.commit()?;
        }
        if version < 6 {
            if version == 5 {
                let backup = home.join("library.v5.backup.db");
                if !backup.exists() {
                    db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
                }
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate6.sql"))?;
            tx.commit()?;
        }
        #[cfg(feature = "ocr")]
        if version < 7 {
            let backup = home.join("library.v6.backup.db");
            if version == 6 && !backup.exists() {
                db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate7.sql"))?;
            tx.commit()?;
        }
        #[cfg(feature = "ocr")]
        if version < 8 {
            let backup = home.join("library.v7.backup.db");
            if version == 7 && !backup.exists() {
                db.execute("VACUUM INTO ?1", [backup.to_string_lossy()])?;
            }
            let tx = db.transaction()?;
            tx.execute_batch(include_str!("../migrate8.sql"))?;
            tx.commit()?;
        }
        #[cfg(feature = "ocr")]
        {
            // FTS tombstones alone can leave readable terms in old segments.
            db.pragma_update(None, "secure_delete", true)?;
            let secure: bool = db.query_row(
                "SELECT EXISTS(SELECT 1 FROM ocr_text_config WHERE k='secure-delete' AND v=1)",
                [],
                |r| r.get(0),
            )?;
            if !secure {
                db.execute(
                    "INSERT INTO ocr_text(ocr_text,rank) VALUES('secure-delete',1)",
                    [],
                )?;
            }
        }
        Ok(Self {
            db,
            cache,
            #[cfg(feature = "ocr")]
            modified: Default::default(),
        })
    }
    pub fn roots(&self) -> Result<Vec<(i64, PathBuf)>> {
        Ok(self
            .db
            .prepare("SELECT id,path FROM roots ORDER BY id")?
            .query_map([], |r| {
                Ok((r.get(0)?, PathBuf::from(r.get::<_, String>(1)?)))
            })?
            .collect::<rusqlite::Result<_>>()?)
    }
    pub fn exclusions(&self) -> Result<Vec<PathBuf>> {
        strings(&self.db, "SELECT path FROM exclusions ORDER BY path")
    }
    pub fn configure(&mut self, method: &str, path: &Path) -> Result<()> {
        let roots = self.roots()?;
        let text = path
            .to_str()
            .ok_or_else(|| anyhow::anyhow!("Invalid path"))?;
        match method {
            "roots.remove" => {
                ensure!(
                    self.db.execute("DELETE FROM roots WHERE path=?1", [text])? == 1,
                    "Unknown folder"
                );
            }
            "exclusions.clear" => {
                let rules = self.exclusions()?;
                ensure!(
                    roots.iter().any(|(_, p)| key(path).starts_with(key(p))),
                    "Unknown folder"
                );
                let tx = self.db.transaction()?;
                for rule in rules.into_iter().filter(|p| key(p).starts_with(key(path))) {
                    tx.execute(
                        "DELETE FROM exclusions WHERE path=?1",
                        [rule.to_string_lossy()],
                    )?;
                }
                tx.commit()?;
            }
            "exclusions.remove" => {
                ensure!(
                    self.db
                        .execute("DELETE FROM exclusions WHERE path=?1", [text])?
                        == 1,
                    "Unknown exclusion"
                );
            }
            "roots.add" | "exclusions.add" => {
                ensure!(
                    path.is_absolute()
                        && plain_dir(path)
                        && !path
                            .components()
                            .any(|c| matches!(c, std::path::Component::ParentDir)),
                    "Folder unavailable"
                );
                let canonical = path.canonicalize()?;
                let home = self.cache.parent().unwrap();
                if method == "roots.add" {
                    ensure!(
                        !overlaps(&canonical, &home.canonicalize()?)
                            || key(path) == key(&home.join("Inbox")),
                        "Cannot monitor the library data folder"
                    );
                    for (_, root) in roots {
                        ensure!(
                            !overlaps(path, &root)
                                && !overlaps(&canonical, &root.canonicalize().unwrap_or(root)),
                            "Folder overlaps an existing folder"
                        );
                    }
                    self.db
                        .execute("INSERT INTO roots(path) VALUES(?1)", [text])?;
                } else {
                    let (id, root) = roots
                        .iter()
                        .find(|(_, p)| key(path).starts_with(key(p)) && key(path) != key(p))
                        .ok_or_else(|| {
                            anyhow::anyhow!("Choose a subfolder of a monitored folder")
                        })?;
                    let base = root.canonicalize()?;
                    ensure!(
                        key(&canonical).starts_with(key(&base))
                            && key(&canonical) != key(&base)
                            && path
                                .ancestors()
                                .take_while(|p| key(p) != key(root))
                                .all(plain_dir),
                        "Choose a regular subfolder without links"
                    );
                    for other in self.exclusions()? {
                        ensure!(key(&other) != key(path), "Subfolder already excluded");
                        ensure!(
                            !overlaps(path, &other),
                            "This rule overlaps an excluded folder. Include it first."
                        );
                    }
                    let tx = self.db.transaction()?;
                    tx.execute(
                        "INSERT INTO exclusions(root,path) VALUES(?1,?2)",
                        params![id, text],
                    )?;
                    // Excluding a folder must purge its index even while paused.
                    let excluded = key(path);
                    for original in strings(&tx, "SELECT path FROM shots")? {
                        if key(&original).starts_with(&excluded) {
                            tx.execute(
                                "DELETE FROM shots WHERE path=?1",
                                [original.to_string_lossy()],
                            )?;
                        }
                    }
                    tx.commit()?;
                }
            }
            _ => anyhow::bail!("Unknown folder action"),
        }
        Ok(())
    }
    pub fn organize(&mut self, method: &str, args: &Value) -> Result<()> {
        let shot = || {
            args["shotId"]
                .as_i64()
                .ok_or_else(|| anyhow::anyhow!("Missing screenshot"))
        };
        let collection = || {
            args["collectionId"]
                .as_i64()
                .ok_or_else(|| anyhow::anyhow!("Missing collection"))
        };
        let enabled = || {
            args["enabled"]
                .as_bool()
                .ok_or_else(|| anyhow::anyhow!("Missing selection"))
        };
        let tx = self.db.transaction()?;
        match method {
            "context.configure" => {
                let apps = args["excludedApps"]
                    .as_str()
                    .ok_or_else(|| anyhow::anyhow!("Expected excluded apps"))?;
                ensure!(
                    apps.len() <= 4096 && !apps.chars().any(char::is_control),
                    "Invalid exclusions"
                );
                tx.execute(
                    "UPDATE settings SET context_enabled=?1, excluded_apps=?2",
                    params![enabled()?, apps],
                )?;
            }
            "shots.app" => {
                let name = args["app"]
                    .as_str()
                    .ok_or_else(|| anyhow::anyhow!("Expected app"))?
                    .trim();
                ensure!(
                    name.chars().count() <= 80
                        && !name.chars().any(char::is_control)
                        && !["unknown", "all apps"]
                            .iter()
                            .any(|v| name.eq_ignore_ascii_case(v)),
                    "Invalid application name"
                );
                let source: Option<String> = tx.query_row(
                    "SELECT detected_app FROM shots WHERE id=?1",
                    [shot()?],
                    |r| r.get(0),
                )?;
                if let Some(source) = source.filter(|_| !name.is_empty()) {
                    let key = source.to_lowercase();
                    match args["scope"].as_str().unwrap_or("future") {
                        "future" => {
                            tx.execute("INSERT INTO app_names VALUES(?1,?2) ON CONFLICT(source) DO UPDATE SET label=excluded.label",params![key,name])?;
                        }
                        "forget" => {
                            tx.execute("DELETE FROM app_names WHERE source=?1", [key])?;
                        }
                        "single" => (),
                        _ => anyhow::bail!("Invalid name scope"),
                    }
                }
                ensure!(tx.execute("UPDATE shots SET app_reason=NULL,app_name=NULLIF(?1,''),app_source=CASE WHEN ?1='' THEN 'cleared' ELSE 'manual' END WHERE id=?2 AND valid=1",params![name,shot()?])?==1,"Screenshot missing");
            }
            "shots.favorite" => {
                ensure!(
                    tx.execute(
                        "UPDATE shots SET favorite=?1 WHERE id=?2 AND valid=1",
                        params![enabled()?, shot()?]
                    )? == 1,
                    "Screenshot unavailable"
                );
            }
            "collections.create" => {
                let name = args["name"].as_str().unwrap_or_default().trim();
                ensure!(
                    !name.is_empty()
                        && name.chars().count() <= 64
                        && !name.chars().any(char::is_control),
                    "Use 1–64 characters"
                );
                ensure!(tx.execute("INSERT INTO collections(name,name_key) VALUES(?1,?2) ON CONFLICT(name_key) DO NOTHING",params![name,name.to_lowercase()])?==1,"That collection already exists");
                if !args["shotId"].is_null() {
                    tx.execute(
                        "INSERT INTO collection_shots VALUES(?1,?2)",
                        params![tx.last_insert_rowid(), shot()?],
                    )?;
                }
            }
            "collections.delete" => {
                ensure!(
                    tx.execute("DELETE FROM collections WHERE id=?1", [collection()?])? == 1,
                    "Collection unavailable"
                );
            }
            "collections.setMembership" => {
                let sql = if enabled()? {
                    "INSERT INTO collection_shots VALUES(?1,?2) ON CONFLICT DO NOTHING"
                } else {
                    "DELETE FROM collection_shots WHERE collection_id=?1 AND shot_id=?2"
                };
                tx.execute(sql, params![collection()?, shot()?])?;
            }
            _ => anyhow::bail!("Unknown organization command"),
        }
        tx.commit()?;
        Ok(())
    }

    fn collections(&self) -> Result<Vec<Value>> {
        let mut sql = self.db.prepare(
            "SELECT c.id,c.name,m.shot_id FROM collections c
            LEFT JOIN collection_shots m ON c.id=m.collection_id ORDER BY c.name_key,m.shot_id",
        )?;
        let mut rows = sql.query([])?;
        let mut result = Vec::new();
        let mut previous = None;
        while let Some(row) = rows.next()? {
            let id = row.get::<_, i64>(0)?;
            if previous != Some(id) {
                result.push(json!({"id":id,"name":row.get::<_,String>(1)?,"shotIds":[]}));
                previous = Some(id);
            }
            if let Some(shot) = row.get::<_, Option<i64>>(2)? {
                result.last_mut().unwrap()["shotIds"]
                    .as_array_mut()
                    .unwrap()
                    .push(json!(shot));
            }
        }
        Ok(result)
    }

    pub fn preferences(&self) -> Result<(bool, String)> {
        Ok(self.db.query_row(
            "SELECT context_enabled,excluded_apps FROM settings",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?)
    }
    pub fn snapshot(&self) -> Result<Value> {
        let mut items = vec![];
        let mut failed = vec![];
        let mut stmt = self.db.prepare(
            "SELECT id,path,valid,favorite,stamp,app_name,app_source,app_reason,detected_app FROM shots ORDER BY id DESC",
        )?;
        let mut rows = stmt.query([])?;
        while let Some(row) = rows.next()? {
            let id: i64 = row.get(0)?;
            let path: String = row.get(1)?;
            let name = Path::new(&path)
                .file_name()
                .unwrap_or_default()
                .to_string_lossy();
            if row.get::<_, bool>(2)? {
                // v2 stores UTC Windows FILETIME values in the metadata stamp.
                // Use the persisted value so offline folders remain in their original groups.
                let stamp: String = row.get(4)?;
                let mut times = stamp
                    .split(':')
                    .take(2)
                    .map(|s| s.parse::<i64>().unwrap_or(0));
                let created = times.next().unwrap_or(0);
                let (time, source) = if created > 0 {
                    (created, "created")
                } else {
                    (times.next().unwrap_or(0), "modified")
                };
                items.push(json!({
                    "id":id, "name":name, "path":path, "favorite":row.get::<_,bool>(3)?,
                    "detectedApp":row.get::<_,Option<String>>(8)?,"app":row.get::<_,Option<String>>(5)?,"appReason":row.get::<_,Option<String>>(7)?,"appSource":row.get::<_,String>(6)?,"stamp":stamp, "thumbnail":format!("{id}.png"),
                    "fileTimeUtc":time, "timeSource":source
                }));
            } else {
                failed.push(name.into_owned());
            }
        }
        let roots = strings(&self.db, "SELECT path FROM roots ORDER BY id")?;
        let offline = strings(&self.db, "SELECT path FROM roots WHERE offline=1")?;
        let paused: bool = self
            .db
            .query_row("SELECT paused FROM settings", [], |r| r.get(0))?;
        Ok(
            json!({"ocrSupported":cfg!(feature="ocr"),"contextEnabled":self.preferences()?.0,"excludedApps":self.preferences()?.1,"items":items,"collections":self.collections()?,"failed":failed,"roots":roots,"offline":offline,"excluded":self.exclusions()?,"paused":paused}),
        )
    }
    pub fn clean(&self) -> Result<()> {
        let valid: HashSet<i64> = self
            .db
            .prepare("SELECT id FROM shots WHERE valid=1")?
            .query_map([], |r| r.get(0))?
            .collect::<rusqlite::Result<_>>()?;
        for file in fs::read_dir(&self.cache)? {
            let path = file?.path();
            if let Some(id) = path
                .file_stem()
                .and_then(|x| x.to_str())
                .and_then(|x| x.parse::<i64>().ok())
                && (path.extension().is_some_and(|x| x == "tmp")
                    || (path.extension().is_some_and(|x| x == "png") && !valid.contains(&id)))
            {
                // Retry transient Windows sharing violations. Never report success
                // for an exclusion while its cache file is still on disk.
                for delay in [0, 30, 90, 180, 350] {
                    thread::sleep(Duration::from_millis(delay));
                    match fs::remove_file(&path) {
                        Ok(()) => break,
                        Err(e) if e.kind() == io::ErrorKind::NotFound => break,
                        Err(e) if delay == 350 => return Err(e.into()),
                        Err(_) => continue,
                    }
                }
            }
        }
        Ok(())
    }
}

struct Candidate {
    root: i64,
    path: PathBuf,
    stamp: String,
}
pub(crate) fn stamp(m: &fs::Metadata) -> String {
    format!("{}:{}:{}", m.creation_time(), m.last_write_time(), m.len())
}

fn enumerate(
    root: i64,
    path: &Path,
    excluded: &[PathBuf],
    files: &mut Vec<Candidate>,
) -> io::Result<()> {
    for entry in fs::read_dir(path)? {
        if super::monitor::paused() {
            break;
        }
        let entry = entry?;
        let path = entry.path();
        let m = entry.metadata()?;
        if m.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT != 0 {
            continue;
        }
        if m.is_dir() {
            if !excluded.iter().any(|p| key(p) == key(&path)) {
                enumerate(root, &path, excluded, files)?
            }
        } else if m.is_file()
            && matches!(
                path.extension()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .to_ascii_lowercase()
                    .as_str(),
                "png" | "jpg" | "jpeg"
            )
        {
            files.push(Candidate {
                root,
                path,
                stamp: stamp(&m),
            });
        }
    }
    Ok(())
}

fn open_stable(file: &Candidate) -> Option<(fs::File, String)> {
    for delay in [0, 80, 160, 320] {
        if super::monitor::paused() {
            break;
        }
        thread::sleep(Duration::from_millis(delay));
        if let Ok(f) = fs::File::open(&file.path) {
            if stamp(&f.metadata().ok()?) != file.stamp {
                return None;
            }
            let mut info = BY_HANDLE_FILE_INFORMATION::default();
            // Volume + file index survives a rename. Creation time reduces false matches on ID reuse.
            let identity = if unsafe { GetFileInformationByHandle(f.as_raw_handle(), &mut info) }
                != 0
                && (info.nFileIndexHigh != 0 || info.nFileIndexLow != 0)
            {
                format!(
                    "{}:{}:{}:{}:{}",
                    info.dwVolumeSerialNumber,
                    info.nFileIndexHigh,
                    info.nFileIndexLow,
                    info.ftCreationTime.dwHighDateTime,
                    info.ftCreationTime.dwLowDateTime
                )
            } else {
                String::new()
            };
            return Some((f, identity));
        }
    }
    None
}

fn preview(f: fs::File, path: &Path) -> Result<(image::DynamicImage, u32, u32)> {
    let img = decode(f, path)?;
    Ok((img.thumbnail(480, 480), img.width(), img.height()))
}

pub(crate) fn decode(f: fs::File, path: &Path) -> Result<image::DynamicImage> {
    let mut reader = image::ImageReader::with_format(
        io::BufReader::new(f),
        image::ImageFormat::from_path(path)?,
    );
    let mut limits = image::Limits::default();
    limits.max_image_width = Some(16384);
    limits.max_image_height = Some(16384);
    limits.max_alloc = Some(256 * 1024 * 1024);
    reader.limits(limits);
    Ok(reader.decode()?)
}

impl Library {
    // Take one metadata snapshot for the burst, then wait once for all changed files.
    pub fn scan(&mut self) -> Result<bool> {
        self.scan_root(None)
    }
    pub fn scan_root(&mut self, target: Option<i64>) -> Result<bool> {
        let excluded = self.exclusions()?;
        let mut files = vec![];
        #[cfg(feature = "ocr")]
        let hints = if target.is_none() {
            std::mem::take(&mut *self.modified.lock().unwrap())
        } else {
            HashSet::new()
        };
        let mut availability = vec![];
        for (id, path) in self.roots()? {
            if target.is_some_and(|v| v != id) {
                continue;
            }
            let start = files.len();
            let ok = plain_dir(&path)
                && enumerate(id, &path, &excluded, &mut files).is_ok()
                && plain_dir(&path);
            availability.push((id, !ok));
            if !ok {
                files.truncate(start)
            }
        }
        let cache = &self.cache;
        let tx = self.db.transaction()?;
        tx.execute_batch(
            "CREATE TEMP TABLE IF NOT EXISTS seen(id INTEGER PRIMARY KEY);DELETE FROM seen;",
        )?;
        for (id, offline) in availability {
            tx.execute(
                "UPDATE roots SET offline=?2 WHERE id=?1 AND offline!=?2",
                params![id, offline],
            )?;
        }
        let mut changed = vec![];
        let total = files.len();
        for file in files {
            if super::monitor::paused() {
                return Ok(false);
            }
            let old: Option<(i64, String, bool)> = tx
                .query_row(
                    "SELECT id,stamp,valid FROM shots WHERE path=?1",
                    [file.path.to_string_lossy()],
                    |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
                )
                .optional()?;
            if let Some((id, ref stamp, valid)) = old {
                tx.execute("INSERT INTO seen VALUES(?1)", [id])?;
                #[cfg(feature = "ocr")]
                let hinted = !hints.is_empty() && hints.contains(&key(&file.path));
                #[cfg(not(feature = "ocr"))]
                let hinted = false;
                if !hinted
                    && stamp == &file.stamp
                    && (!valid || cache.join(format!("{id}.png")).is_file())
                {
                    continue;
                }
            }
            changed.push((file, old.map(|v| v.0)));
        }
        if !changed.is_empty() {
            thread::sleep(Duration::from_millis(160));
        }
        let mut retry = false;
        let unchanged = total - changed.len();
        for (index, (file, existing)) in changed.into_iter().enumerate() {
            super::monitor::report(unchanged + index, total);
            if super::monitor::paused() {
                return Ok(false);
            }
            let Some((f, identity)) = open_stable(&file) else {
                retry = true;
                continue;
            };
            let path = file.path.to_string_lossy();
            let mut id = existing;
            if id.is_none() && !identity.is_empty() {
                // Never steal an extant hard link, a copy or a record on an offline volume.
                let previous:Option<(i64,String)>=tx.query_row("SELECT id,path FROM shots WHERE identity=?1 AND (?2 IS NULL OR root=?2) AND root IN (SELECT id FROM roots WHERE offline=0) AND id NOT IN seen LIMIT 1",params![&identity,target],|r|Ok((r.get(0)?,r.get(1)?))).optional()?;
                if let Some((old, name)) = previous
                    && (key(Path::new(&name)) == key(&file.path)
                        || matches!(Path::new(&name).try_exists(), Ok(false)))
                {
                    id = Some(old)
                }
            }
            let new_item = id.is_none();
            #[cfg(feature = "ocr")]
            let content_match = if let Some(id) = id {
                crate::ocr::same_content(&tx, id, &f)?
            } else {
                None
            };
            let image = preview(f, &file.path);
            if !fs::metadata(&file.path).is_ok_and(|m| stamp(&m) == file.stamp) {
                retry = true;
                continue;
            }
            #[cfg(feature = "ocr")]
            if content_match == Some(true) && image.is_ok() {
                tx.execute("UPDATE ocr_jobs SET verified=1 WHERE shot=?1", [id])?;
            }
            #[cfg(feature = "ocr")]
            if content_match == Some(false) && image.is_ok() {
                // A watcher can report an overwrite with the same length and timestamps.
                let removed = tx.execute(
                    "DELETE FROM ocr_jobs WHERE shot=?1 AND EXISTS(
                    SELECT 1 FROM shots WHERE id=?1 AND stamp=?2 AND identity=?3 AND valid=1)",
                    params![id, file.stamp, identity],
                )?;
                if removed == 1 {
                    tx.execute("INSERT INTO ocr_jobs(shot) SELECT ?1 WHERE (SELECT ocr_mode FROM settings)!='off'",[id])?;
                }
            }
            let id=tx.query_row("INSERT INTO shots(id,root,path,identity,stamp,valid) VALUES(?1,?2,?3,?4,?5,?6)
 ON CONFLICT(id) DO UPDATE SET root=excluded.root,path=excluded.path,identity=excluded.identity,stamp=excluded.stamp,valid=excluded.valid RETURNING id",
 params![id,file.root,path,identity,file.stamp,image.is_ok()],|row|row.get::<_,i64>(0))?;
            #[cfg(feature = "ocr")]
            if content_match == Some(true) {
                tx.execute("UPDATE ocr_jobs SET verified=0 WHERE shot=?1", [id])?;
            }
            tx.execute("INSERT OR IGNORE INTO seen VALUES(?1)", [id])?;
            if let Ok((img, w, h)) = image {
                if new_item {
                    let (app, reason) =
                        match crate::context::estimate(&file.path, &file.stamp, w, h) {
                            Ok((app, reason)) => (Some(app), reason),
                            Err(reason) => (None, reason),
                        };
                    apply_detection(&tx, id, app.as_deref(), reason)?;
                }
                let tmp = cache.join(format!("{id}.tmp"));
                img.save_with_format(&tmp, image::ImageFormat::Png)?;
                fs::rename(tmp, cache.join(format!("{id}.png")))?;
            }
        }
        if super::monitor::paused() {
            return Ok(false);
        }
        super::monitor::report(total, total);
        // A locked rename target has no readable file ID yet. Keep its former row
        // until the next complete pass so favorite metadata survives the move.
        if !retry {
            tx.execute("DELETE FROM shots WHERE (?1 IS NULL OR root=?1) AND root IN (SELECT id FROM roots WHERE offline=0) AND id NOT IN seen",[target])?;
        }
        tx.commit()?;
        self.clean()?;
        Ok(retry)
    }
}

pub(crate) fn apply_detection(
    db: &Connection,
    id: i64,
    source: Option<&str>,
    reason: &str,
) -> Result<()> {
    let label = if let Some(stem) = source {
        let saved: Option<String> = db
            .query_row(
                "SELECT label FROM app_names WHERE source=?1",
                [stem.to_lowercase()],
                |r| r.get(0),
            )
            .optional()?;
        Some(saved.unwrap_or_else(|| crate::context::display_name(stem).to_owned()))
    } else {
        None
    };
    db.execute("UPDATE shots SET detected_app=?1,app_name=?2,app_reason=?3,app_source=CASE WHEN ?1 IS NULL THEN 'unknown' ELSE 'estimated' END WHERE id=?4 AND app_source='unknown'",params![source,label,reason,id])?;
    Ok(())
}
