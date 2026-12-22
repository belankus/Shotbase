//! One durable queue, one low-priority worker. Never decode under the monitor mutex.
use crate::{library, monitor};
#[path = "ocr_policy.rs"]
mod policy;
use policy::{Conditions, Policy};
use sha2::{Digest, Sha256};
use std::io::{Read, Seek};

use anyhow::{Result, ensure};
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Value, json};
use std::{fs, path::PathBuf, sync::OnceLock, thread, time::Duration};
use windows::{
    Graphics::Imaging::{BitmapPixelFormat, SoftwareBitmap},
    Media::Ocr::OcrEngine,
    Storage::Streams::DataWriter,
    Win32::System::{
        Threading::{GetCurrentThread, SetThreadPriority, THREAD_PRIORITY_BELOW_NORMAL},
        WinRT::{RO_INIT_MULTITHREADED, RoInitialize},
    },
};

fn digest(mut file: &fs::File) -> std::io::Result<[u8; 32]> {
    let mut sha = Sha256::new();
    let mut buf = [0u8; 32768];
    loop {
        let n = file.read(&mut buf)?;
        if n == 0 {
            break;
        }
        sha.update(&buf[..n]);
    }
    file.rewind()?;
    Ok(sha.finalize().into())
}

// Only recheck indexed files when the scanner already needs a new preview.
pub(crate) fn same_content(db: &Connection, id: i64, file: &fs::File) -> Result<Option<bool>> {
    let previous: Option<Vec<u8>> = db
        .query_row(
            "SELECT digest FROM ocr_jobs WHERE shot=?1 AND digest IS NOT NULL",
            [id],
            |r| r.get(0),
        )
        .optional()?;
    Ok(match previous {
        Some(bytes) => Some(bytes == digest(file)?),
        None => None,
    })
}
static WORKER: OnceLock<thread::Thread> = OnceLock::new();
pub fn wake() {
    if let Some(worker) = WORKER.get() {
        worker.unpark();
    }
}

// Return a bit per term so the Gallery can combine OCR with filename and app matches.
// Quote each phrase for FTS5. Only the trailing prefix operator is generated here.
pub fn search(db: &Connection, args: &Value) -> Result<Value> {
    let terms = args["terms"]
        .as_array()
        .ok_or_else(|| anyhow::anyhow!("Missing terms"))?;
    ensure!(terms.len() <= 32, "Too many search terms");
    let mut hits = std::collections::HashMap::<i64, u32>::new();
    let mut expressions = Vec::new();
    let mut query = db.prepare_cached("SELECT rowid FROM ocr_text WHERE ocr_text MATCH ?1")?;
    for (i, term) in terms.iter().enumerate() {
        let term = term
            .as_str()
            .ok_or_else(|| anyhow::anyhow!("Invalid search term"))?;
        ensure!(
            term.len() <= 1024 && !term.chars().any(char::is_control),
            "Invalid search term"
        );
        if !term.chars().any(char::is_alphanumeric) {
            continue;
        }
        let expr = format!("\"{}\"*", term.replace('"', "\"\""));
        for id in query.query_map([&expr], |r| r.get::<_, i64>(0))? {
            *hits.entry(id?).or_default() |= 1u32 << i;
        }
        expressions.push(expr);
    }
    let mut previews = Vec::new();
    if args["preview"] == true && !expressions.is_empty() {
        let mut stmt = db.prepare_cached(
            "SELECT rowid,substr(snippet(ocr_text,0,'','','…',14),1,200)
            FROM ocr_text WHERE ocr_text MATCH ?1 ORDER BY rank LIMIT 8",
        )?;
        let mut rows = stmt.query([expressions.join(" AND ")])?;
        while let Some(row) = rows.next()? {
            previews.push(json!({"id":row.get::<_,i64>(0)?,"snippet":row.get::<_,String>(1)?}));
        }
    }
    Ok(json!({"hits":hits,"previews":previews}))
}
pub fn request(db: &mut Connection, method: &str, args: &Value) -> Result<Value> {
    let shot = || {
        args["shotId"]
            .as_i64()
            .ok_or_else(|| anyhow::anyhow!("Missing shotId"))
    };
    let tx = db.transaction()?;
    match method {
        "ocr.configure" => {
            let mode = args["mode"].as_str().unwrap_or_default();
            ensure!(matches!(mode, "off" | "new" | "all"), "Invalid OCR mode");
            for (key, sql) in [
                ("idleOnly", "UPDATE settings SET ocr_idle_only=?1"),
                ("pauseOnBattery", "UPDATE settings SET ocr_pause_battery=?1"),
            ] {
                if let Some(v) = args.get(key) {
                    tx.execute(
                        sql,
                        [v.as_bool()
                            .ok_or_else(|| anyhow::anyhow!("Expected boolean"))?],
                    )?;
                }
            }
            let changed =
                tx.execute("UPDATE settings SET ocr_mode=?1 WHERE ocr_mode!=?1", [mode])?;
            if mode == "all" {
                tx.execute(
                    "INSERT OR IGNORE INTO ocr_jobs(shot,priority) SELECT id,2 FROM shots WHERE valid=1",
                    [],
                )?;
            } else if changed > 0 {
                if mode == "off" {
                    // Restore completed results before dropping pending jobs.
                    tx.execute(
                        "UPDATE ocr_jobs SET status=CASE WHEN EXISTS(
                        SELECT 1 FROM ocr_text WHERE rowid=ocr_jobs.shot)
                        THEN 'indexed' ELSE 'empty' END
                        WHERE engine IS NOT NULL AND status IN ('queued','processing')",
                        [],
                    )?;
                }
                tx.execute(
                    "DELETE FROM ocr_jobs WHERE status IN ('queued','processing') AND (?1='off' OR priority>=2)",
                    [mode],
                )?;
            }
        }
        "ocr.pause" => {
            let value = args["paused"]
                .as_bool()
                .ok_or_else(|| anyhow::anyhow!("Missing paused"))?;
            tx.execute("UPDATE settings SET ocr_paused=?1", [value])?;
        }
        "ocr.enhance" => {
            ensure!(enhanced_runtime().is_some(), "Enhanced OCR unavailable");
            queue_enhanced(&tx, shot()?)?;
        }
        "ocr.enqueue" => {
            let n=tx.execute("INSERT INTO ocr_jobs(shot,priority)
                SELECT id,1 FROM shots WHERE id=?1 AND valid=1 AND (SELECT ocr_mode FROM settings)!='off'
                ON CONFLICT(shot) DO UPDATE SET priority=1,status='queued',processed=NULL,error=NULL
                WHERE ocr_jobs.status IN ('queued','failed')",[shot()?])?;
            ensure!(n == 1, "Cannot queue OCR");
        }
        "ocr.rerun" => {
            let count = tx.execute(
                "UPDATE ocr_jobs SET priority=1,status='queued',error=NULL
                WHERE shot=?1 AND status IN ('indexed','empty')
                AND (SELECT ocr_mode FROM settings)!='off'",
                [shot()?],
            )?;
            ensure!(count == 1, "Cannot rerun OCR");
        }
        "ocr.clear" => {
            tx.execute("DELETE FROM ocr_jobs", [])?;
            // Discard segments created before FTS secure-delete was enabled.
            tx.execute("INSERT INTO ocr_text(ocr_text) VALUES('rebuild')", [])?;
            tx.execute("UPDATE settings SET ocr_mode='off',ocr_paused=0", [])?;
        }
        "ocr.retry" => {
            let count = tx.execute(
                "UPDATE ocr_jobs SET status='queued',priority=3,error=NULL,processed=NULL
                 WHERE shot=?1 AND status='failed' AND (SELECT ocr_mode FROM settings)!='off'",
                [shot()?],
            )?;
            ensure!(count == 1, "Cannot retry OCR");
        }
        "ocr.get" => {
            return Ok(tx.query_row(
                "SELECT coalesce(j.status,'not_indexed'),t.body,j.engine,j.processed,j.error
                 FROM shots s LEFT JOIN ocr_jobs j ON j.shot=s.id
                 LEFT JOIN ocr_text t ON t.rowid=s.id WHERE s.id=?1 AND s.valid=1",
                [shot()?],
                |r| {
                    Ok(json!({
                        "enhancedAvailable":enhanced_runtime().is_some(),
                        "status":r.get::<_,String>(0)?,
                        "text":r.get::<_,Option<String>>(1)?,
                        "engine":r.get::<_,Option<String>>(2)?,
                        "processed":r.get::<_,Option<i64>>(3)?,
                        "error":r.get::<_,Option<String>>(4)?
                    }))
                },
            )?);
        }
        "ocr.status" => (),
        _ => anyhow::bail!("Unknown OCR request"),
    }
    let mode: String = tx.query_row("SELECT ocr_mode FROM settings", [], |r| r.get(0))?;
    let policy = Policy::load(&tx, Conditions::current())?;
    let mut result = json!({"mode":mode,"paused":monitor::paused()||policy.paused,"ocrPaused":policy.paused,"monitoringPaused":monitor::paused(),
        "idleOnly":policy.idle_only,"pauseOnBattery":policy.pause_battery,"onBattery":policy.conditions.battery,
        "lowPower":policy.conditions.low,"systemCpuPercent":policy.conditions.cpu,"bulkCpuLimit":policy::CPU_LIMIT,"bulkWait":policy.bulk_reason(),"queued":0,"processing":0,"indexed":0,"empty":0,"failed":0});
    {
        let mut stmt = tx.prepare("SELECT status,count(*) FROM ocr_jobs GROUP BY status")?;
        let mut rows = stmt.query([])?;
        while let Some(row) = rows.next()? {
            result[row.get::<_, String>(0)?] = json!(row.get::<_, i64>(1)?);
        }
    }
    // Page-sized status only. Extracted text stays out of library snapshots.
    if let Some(ids) = args.get("ids") {
        let ids = ids
            .as_array()
            .ok_or_else(|| anyhow::anyhow!("Expected screenshot IDs"))?;
        ensure!(
            ids.len() <= 60 && ids.iter().all(Value::is_i64),
            "Invalid OCR page"
        );
        let mut states = json!({});
        let mut stmt = tx.prepare(
            "SELECT shot,status FROM ocr_jobs
            WHERE shot IN (SELECT value FROM json_each(?1))",
        )?;
        let mut rows = stmt.query([serde_json::to_string(ids)?])?;
        while let Some(row) = rows.next()? {
            states[row.get::<_, i64>(0)?.to_string()] = json!(row.get::<_, String>(1)?);
        }
        result["states"] = states;
    }
    if result["queued"] != 0 {
        let priority: Option<i64> = tx
            .query_row(
                "SELECT j.priority FROM ocr_jobs j JOIN shots s ON j.shot=s.id
             JOIN roots r ON r.id=s.root WHERE j.status='queued' AND r.offline=0
             ORDER BY j.priority,j.shot DESC LIMIT 1",
                [],
                |r| r.get(0),
            )
            .optional()?;
        result["waitingFor"] = match priority {
            None => json!("offline"),
            Some(0) if policy.conditions.low => json!("low_power"),
            Some(-1..=1) => Value::Null,
            Some(_) => json!(policy.bulk_reason()),
        };
    }
    tx.commit()?;
    if method != "ocr.status" {
        wake();
    }
    Ok(result)
}

// Priority -1 is reserved for explicit single-image Paddle requests.
fn queue_enhanced(db: &Connection, id: i64) -> Result<()> {
    let n = db.execute(
        "INSERT INTO ocr_jobs(shot,priority)
        SELECT id,-1 FROM shots WHERE id=?1 AND valid=1 AND (SELECT ocr_mode FROM settings)!='off'
        ON CONFLICT(shot) DO UPDATE SET priority=-1,status='queued',error=NULL
        WHERE ocr_jobs.status IN ('indexed','empty','failed','queued')",
        [id],
    )?;
    ensure!(n == 1, "Cannot queue Enhanced OCR");
    Ok(())
}

#[cfg(feature = "store")]
fn enhanced_runtime() -> Option<PathBuf> {
    None
}

#[cfg(not(feature = "store"))]
fn enhanced_runtime() -> Option<PathBuf> {
    let path = match std::env::var_os("SHOTBASE_ENHANCED_PYTHON") {
        Some(python) => PathBuf::from(python),
        None => {
            let root = PathBuf::from(std::env::var_os("LOCALAPPDATA")?)
                .join("ShotbaseEnhanced")
                .join("ppocr-v5-0.2.0");
            if !root.join("ready").is_file() {
                return None;
            }
            root.join("Scripts").join("python.exe")
        }
    };
    (path.is_absolute() && path.is_file()).then_some(path)
}

#[cfg(not(feature = "store"))]
fn paddle(image: image::DynamicImage) -> Result<String> {
    use std::{
        io::Write,
        os::windows::process::CommandExt,
        process::{Command, Stdio},
    };
    let python = enhanced_runtime().ok_or_else(|| anyhow::anyhow!("Missing runtime"))?;
    let pixels = image.into_rgb8();
    let mut child = Command::new(python)
        .args(["-I", "-B", "-c", include_str!("enhanced.py")])
        .arg(pixels.width().to_string())
        .arg(pixels.height().to_string())
        .creation_flags(0x08000000)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()?;
    let sent = child.stdin.take().unwrap().write_all(pixels.as_raw());
    drop(pixels);
    let output = child.wait_with_output()?;
    sent?;
    ensure!(output.status.success(), "Enhanced OCR failed");
    Ok(serde_json::from_slice(&output.stdout)?)
}

struct Job {
    enhanced: bool,
    token: i64,
    path: PathBuf,
    root: PathBuf,
    stamp: String,
}
#[cfg(test)]
fn claim(db: &mut Connection) -> Result<Option<Job>> {
    claim_when(
        db,
        Conditions {
            cpu: Some(0.0),
            ..Default::default()
        },
    )
}
fn claim_when(db: &mut Connection, conditions: Conditions) -> Result<Option<Job>> {
    let policy = Policy::load(db, conditions)?;
    if policy.paused {
        return Ok(None);
    }
    if monitor::paused() {
        return Ok(None);
    }
    let tx = db.transaction()?;
    let job = tx
        .query_row(
            "SELECT j.job,s.path,r.path,s.stamp,j.priority=-1 FROM ocr_jobs j
         JOIN shots s ON s.id=j.shot JOIN roots r ON s.root=r.id
         WHERE j.status='queued' AND r.offline=0 AND s.valid=1
         AND (SELECT ocr_mode FROM settings)!='off' AND (j.priority IN (-1,1) OR (j.priority=0 AND ?1) OR (j.priority>=2 AND ?2))
         ORDER BY j.priority,j.shot DESC LIMIT 1",
            [!conditions.low,policy.bulk_reason().is_none()],
            |r| {
                Ok(Job {
                    token: r.get(0)?,
                    path: PathBuf::from(r.get::<_, String>(1)?),
                    root: PathBuf::from(r.get::<_, String>(2)?),
                    stamp: r.get(3)?,
                    enhanced:r.get(4)?,
                })
            },
        )
        .optional()?;
    if let Some(job) = &job {
        tx.execute(
            "UPDATE ocr_jobs SET status='processing' WHERE job=?1",
            [job.token],
        )?;
    }
    tx.commit()?;
    Ok(job)
}

type Outcome = std::result::Result<(String, String, [u8; 32]), &'static str>;
fn finish(db: &mut Connection, job: &Job, outcome: &Outcome) -> Result<()> {
    let tx = db.transaction()?;
    // Removing a shot, replacing its contents or clearing OCR invalidates the token.
    let shot: Option<i64> = tx
        .query_row(
            "SELECT shot FROM ocr_jobs WHERE job=?1 AND status='processing'",
            [job.token],
            |r| r.get(0),
        )
        .optional()?;
    let Some(id) = shot else { return Ok(()) };
    if monitor::paused()
        || tx.query_row("SELECT ocr_paused FROM settings", [], |r| {
            r.get::<_, bool>(0)
        })?
    {
        tx.execute(
            "UPDATE ocr_jobs SET status='queued' WHERE job=?1",
            [job.token],
        )?;
    } else {
        let (status, engine, error) = match outcome {
            Ok((lang, text, hash)) => {
                tx.execute(
                    "UPDATE ocr_jobs SET digest=?1 WHERE job=?2",
                    params![hash.as_slice(), job.token],
                )?;
                tx.execute("DELETE FROM ocr_text WHERE rowid=?1", [id])?;
                let state = if text.trim().is_empty() {
                    "empty"
                } else {
                    tx.execute(
                        "INSERT INTO ocr_text(rowid,body) VALUES(?1,?2)",
                        params![id, text],
                    )?;
                    "indexed"
                };
                (state, Some(lang), None)
            }
            Err(e) => {
                // Keep the previous text and its timestamp when re-recognition fails.
                let restored=tx.execute("UPDATE ocr_jobs SET error=?1,status=CASE WHEN EXISTS(
                    SELECT 1 FROM ocr_text WHERE rowid=ocr_jobs.shot) THEN 'indexed' ELSE 'empty' END
                    WHERE job=?2 AND engine IS NOT NULL",params![e,job.token])?;
                if restored == 1 {
                    tx.commit()?;
                    return Ok(());
                }
                ("failed", None, Some(e))
            }
        };
        tx.execute(
            "UPDATE ocr_jobs SET status=?1,engine=?2,error=?3,processed=unixepoch() WHERE job=?4",
            params![status, engine, error, job.token],
        )?;
    }
    tx.commit()?;
    Ok(())
}

fn recognize(job: &Job, engine: &mut Option<OcrEngine>) -> Outcome {
    let path = &job.path;
    if !path.starts_with(&job.root)
        || !library::plain_dir(&job.root)
        || !path
            .ancestors()
            .skip(1)
            .take_while(|p| *p != job.root)
            .all(library::plain_dir)
        || !fs::symlink_metadata(path).is_ok_and(|m| m.is_file() && !m.is_symlink())
    {
        return Err("unavailable");
    }
    let f = fs::File::open(path).map_err(|_| "unavailable")?;
    if library::stamp(&f.metadata().map_err(|_| "unavailable")?) != job.stamp {
        return Err("changed");
    }
    let hash = digest(&f).map_err(|_| "read")?;
    let image = library::decode(f, path).map_err(|_| "decode")?;
    // An older package may have left an enhanced job in the durable queue.
    #[cfg(feature = "store")]
    if job.enhanced {
        return Err("enhanced");
    }
    #[cfg(not(feature = "store"))]
    if job.enhanced {
        let text = paddle(image).map_err(|_| "enhanced")?;
        if !fs::metadata(path).is_ok_and(|m| library::stamp(&m) == job.stamp) {
            return Err("changed");
        }
        return Ok(("paddle/v5-latin".into(), text, hash));
    }
    if engine.is_none() {
        *engine = Some(
            OcrEngine::TryCreateFromUserProfileLanguages().map_err(|_| "language_unavailable")?,
        );
    }
    let ocr = engine.as_ref().unwrap();
    let max = OcrEngine::MaxImageDimension()
        .map_err(|_| "engine")?
        .min(4096);
    let image = if image.width().max(image.height()) > max {
        image.thumbnail(max, max)
    } else {
        image
    };
    let pixels = image.into_luma8();
    let writer = DataWriter::new().map_err(|_| "buffer")?;
    writer.WriteBytes(pixels.as_raw()).map_err(|_| "buffer")?;
    let buf = writer.DetachBuffer().map_err(|_| "buffer")?;
    let bitmap = SoftwareBitmap::CreateCopyFromBuffer(
        &buf,
        BitmapPixelFormat::Gray8,
        pixels.width() as i32,
        pixels.height() as i32,
    )
    .map_err(|_| "bitmap")?;
    let lines = ocr
        .RecognizeAsync(&bitmap)
        .and_then(|op| op.join())
        .and_then(|res| res.Lines())
        .map_err(|_| "recognition")?;
    let mut parts = Vec::new();
    for i in 0..lines.Size().map_err(|_| "recognition")? {
        let line = lines
            .GetAt(i)
            .and_then(|l| l.Text())
            .map_err(|_| "recognition")?;
        parts.push(line.to_string());
    }
    let text = parts.join("\n");
    let lang = ocr
        .RecognizerLanguage()
        .and_then(|l| l.LanguageTag())
        .map_err(|_| "language_unavailable")?;
    if !fs::metadata(path).is_ok_and(|m| library::stamp(&m) == job.stamp) {
        return Err("changed");
    }
    Ok((format!("windows/{lang}"), text, hash))
}

fn recover(db: &mut Connection) -> Result<()> {
    db.execute(
        "UPDATE ocr_jobs SET status='queued' WHERE status='processing'",
        [],
    )?;
    Ok(())
}
pub fn start() -> Result<()> {
    monitor::with_db(recover)?;
    let handle = thread::Builder::new()
        .name("shotbase-ocr".into())
        .spawn(|| {
            // SAFETY: this dedicated worker owns the apartment for its process lifetime.
            let ready = unsafe {
                let _ = SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
                RoInitialize(RO_INIT_MULTITHREADED).is_ok()
            };
            let mut engine = None;
            loop {
                match monitor::with_db(|db|claim_when(db,Conditions::current())) {
                    Ok(Some(job)) => {
                        let result = if ready {
                            recognize(&job, &mut engine)
                        } else {
                            Err("winrt")
                        };
                        while monitor::with_db(|db| finish(db, &job, &result)).is_err() {
                            thread::sleep(Duration::from_secs(2));
                        }
                    }
                    Ok(None) => {
                        engine = None;
                        let delay=monitor::with_db(|db|{
                            let waiting:bool=db.query_row(
                                "SELECT EXISTS(SELECT 1 FROM ocr_jobs WHERE status='queued') AND NOT ocr_paused FROM settings",[],|r|r.get(0))?;
                            if !waiting || monitor::paused(){return Ok(None)}
                            let reason=Policy::load(db,Conditions::current())?.bulk_reason();
                            Ok(Some(match reason {
                                Some("cpu_unknown"|"cpu")=>1,
                                _=>10
                            }))
                        });
                        match delay {
                            Ok(None)=>thread::park(),
                            Ok(Some(seconds))=>thread::park_timeout(Duration::from_secs(seconds)),
                            Err(_)=>thread::park_timeout(Duration::from_secs(2))
                        }
                    }
                    Err(_) => thread::sleep(Duration::from_secs(2)),
                }
            }
        })?;
    WORKER
        .set(handle.thread().clone())
        .map_err(|_| anyhow::anyhow!("Worker already started"))?;
    wake();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fixture() -> Result<Connection> {
        let db = Connection::open_in_memory()?;
        db.execute_batch("PRAGMA foreign_keys=ON;")?;
        for migration in [
            include_str!("../schema.sql"),
            include_str!("../migrate2.sql"),
            include_str!("../migrate3.sql"),
            include_str!("../migrate4.sql"),
            include_str!("../migrate5.sql"),
            include_str!("../migrate6.sql"),
            include_str!("../migrate7.sql"),
            include_str!("../migrate8.sql"),
        ] {
            db.execute_batch(migration)?;
        }
        db.execute("INSERT INTO shots(root,path) VALUES(1,'first.png')", [])?;
        Ok(db)
    }
    fn hits(db: &Connection) -> Result<i64> {
        Ok(db.query_row(
            "SELECT count(*) FROM ocr_text WHERE ocr_text MATCH 'invoice'",
            [],
            |r| r.get(0),
        )?)
    }
    fn result() -> Outcome {
        Ok(("windows/en-US".into(), "invoice".into(), [1; 32]))
    }

    #[test]
    fn invalidation_and_privacy() -> Result<()> {
        let mut db = fixture()?;
        assert!(claim(&mut db)?.is_none());
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let stale = claim(&mut db)?.unwrap();
        db.execute("UPDATE shots SET stamp='changed'", [])?;
        finish(&mut db, &stale, &result())?;
        assert_eq!(hits(&db)?, 0);
        let fresh = claim(&mut db)?.unwrap();
        finish(&mut db, &fresh, &result())?;
        db.execute("UPDATE shots SET path='moved.png'", [])?;
        assert_eq!(hits(&db)?, 1);
        assert!(claim(&mut db)?.is_none());
        db.execute("UPDATE shots SET valid=0", [])?;
        assert_eq!(hits(&db)?, 0);
        db.execute("UPDATE shots SET valid=1", [])?;
        let removed = claim(&mut db)?.unwrap();
        request(&mut db, "ocr.clear", &json!({}))?;
        finish(&mut db, &removed, &result())?;
        assert_eq!(hits(&db)?, 0);
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let current = claim(&mut db)?.unwrap();
        finish(&mut db, &current, &result())?;
        db.execute("DELETE FROM shots", [])?;
        assert_eq!(hits(&db)?, 0);
        Ok(())
    }
    #[test]
    fn new_recovery_retry_empty_and_off() -> Result<()> {
        let mut db = fixture()?;
        let mode = json!({"mode":"new"});
        request(&mut db, "ocr.configure", &mode)?;
        db.execute(
            "INSERT INTO shots(root,path) VALUES(1,'second.png'),(1,'latest.png')",
            [],
        )?;
        assert_eq!(request(&mut db, "ocr.configure", &mode)?["queued"], 2);
        let job = claim(&mut db)?.unwrap();
        assert_eq!(job.path, PathBuf::from("latest.png"));
        recover(&mut db)?;
        let resumed = claim(&mut db)?.unwrap();
        assert_eq!(resumed.token, job.token);
        finish(&mut db, &resumed, &Err("decode"))?;
        let args = json!({"shotId":3});
        assert_eq!(request(&mut db, "ocr.get", &args)?["error"], "decode");
        request(&mut db, "ocr.retry", &args)?;
        let next = claim(&mut db)?.unwrap();
        assert_eq!(next.path, PathBuf::from("second.png"));
        finish(&mut db, &next, &Err("decode"))?;
        let retry = claim(&mut db)?.unwrap();
        assert_eq!(retry.path, PathBuf::from("latest.png"));
        finish(
            &mut db,
            &retry,
            &Ok(("windows/en-US".into(), " ".into(), [1; 32])),
        )?;
        assert_eq!(request(&mut db, "ocr.get", &args)?["status"], "empty");
        request(&mut db, "ocr.enqueue", &json!({"shotId":2}))?;
        let late = claim(&mut db)?.unwrap();
        request(&mut db, "ocr.configure", &json!({"mode":"off"}))?;
        finish(&mut db, &late, &result())?;
        assert_eq!(hits(&db)?, 0);
        assert!(claim(&mut db)?.is_none());
        Ok(())
    }

    #[test]
    fn manual_pause_and_power_gates() -> Result<()> {
        let mut db = fixture()?;
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let busy = Conditions {
            cpu: Some(0.0),
            active: true,
            ..Default::default()
        };
        let battery = Conditions {
            cpu: Some(0.0),
            battery: true,
            ..Default::default()
        };
        let low = Conditions {
            low: true,
            ..battery
        };
        assert!(claim_when(&mut db, busy)?.is_none());
        assert!(claim_when(&mut db, battery)?.is_none());
        db.execute("INSERT INTO shots(root,path) VALUES(1,'fresh.png')", [])?;
        assert!(claim_when(&mut db, low)?.is_none());
        request(&mut db, "ocr.enqueue", &json!({"shotId":1}))?;
        let fresh = claim_when(&mut db, battery)?.unwrap();
        assert_eq!(fresh.path, PathBuf::from("fresh.png"));
        request(&mut db, "ocr.pause", &json!({"paused":true}))?;
        finish(&mut db, &fresh, &result())?;
        assert_eq!(hits(&db)?, 0);
        assert!(claim(&mut db)?.is_none());
        request(&mut db, "ocr.pause", &json!({"paused":false}))?;
        let manual = claim_when(&mut db, low)?.unwrap();
        assert_eq!(manual.path, PathBuf::from("first.png"));
        finish(&mut db, &manual, &result())?;
        assert_eq!(claim_when(&mut db, busy)?.unwrap().token, fresh.token);
        Ok(())
    }
    #[test]
    fn cpu_gates_only_bulk_and_retries() -> Result<()> {
        let mut db = fixture()?;
        request(
            &mut db,
            "ocr.configure",
            &json!({"mode":"all","idleOnly":false}),
        )?;
        let sample = |cpu| Conditions {
            cpu,
            ..Default::default()
        };
        for value in [None, Some(30.0), Some(90.0)] {
            assert!(claim_when(&mut db, sample(value))?.is_none());
        }
        let bulk = claim_when(&mut db, sample(Some(29.99)))?.unwrap();
        finish(&mut db, &bulk, &Err("decode"))?;
        request(&mut db, "ocr.retry", &json!({"shotId":1}))?;
        assert!(claim_when(&mut db, sample(Some(30.0)))?.is_none());
        db.execute("INSERT INTO shots(root,path) VALUES(1,'new.png')", [])?;
        let fresh = claim_when(&mut db, sample(Some(75.0)))?.unwrap();
        assert_eq!(fresh.path, PathBuf::from("new.png"));
        finish(&mut db, &fresh, &result())?;
        request(&mut db, "ocr.enqueue", &json!({"shotId":1}))?;
        assert!(claim_when(&mut db, sample(Some(75.0)))?.is_some());
        Ok(())
    }
    #[test]
    fn configurable_bulk_policy() -> Result<()> {
        let mut db = fixture()?;
        let config = json!({"mode":"all","idleOnly":false,"pauseOnBattery":false});
        request(&mut db, "ocr.configure", &config)?;
        let active = Conditions {
            active: true,
            battery: true,
            low: false,
            cpu: Some(0.0),
        };
        assert!(
            claim_when(
                &mut db,
                Conditions {
                    low: true,
                    ..active
                }
            )?
            .is_none()
        );
        assert!(claim_when(&mut db, active)?.is_some());
        Ok(())
    }
    #[test]
    fn gallery_page_status_excludes_text() -> Result<()> {
        let mut db = fixture()?;
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let job = claim(&mut db)?.unwrap();
        finish(&mut db, &job, &result())?;
        let page = request(&mut db, "ocr.status", &json!({"ids":[1,2]}))?;
        assert_eq!(page["states"], json!({"1":"indexed"}));
        assert!(!page.to_string().contains("invoice"));
        assert!(request(&mut db, "ocr.status", &json!({"ids":vec![1;61]})).is_err());
        request(&mut db, "ocr.clear", &json!({}))?;
        assert_eq!(
            request(&mut db, "ocr.status", &json!({"ids":[1]}))?["states"],
            json!({})
        );
        Ok(())
    }
    #[test]
    fn rerun_preserves_or_replaces_previous_text_atomically() -> Result<()> {
        let mut db = fixture()?;
        let args = json!({"shotId":1});
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let original = claim(&mut db)?.unwrap();
        finish(&mut db, &original, &result())?;
        request(&mut db, "ocr.rerun", &args)?;
        let attempt = claim(&mut db)?.unwrap();
        assert!(request(&mut db, "ocr.rerun", &args).is_err());
        finish(&mut db, &attempt, &Err("recognition"))?;
        let row = request(&mut db, "ocr.get", &args)?;
        assert_eq!(row["error"], "recognition");
        assert_eq!(row["text"], "invoice");
        assert_eq!(hits(&db)?, 1);
        request(&mut db, "ocr.rerun", &args)?;
        let cancelled = claim(&mut db)?.unwrap();
        request(&mut db, "ocr.configure", &json!({"mode":"off"}))?;
        finish(
            &mut db,
            &cancelled,
            &Ok(("windows/en-US".into(), String::new(), [1; 32])),
        )?;
        assert_eq!(hits(&db)?, 1);
        assert!(request(&mut db, "ocr.rerun", &args).is_err());
        request(&mut db, "ocr.configure", &json!({"mode":"new"}))?;
        for replacement in ["updated", "", "new text"] {
            request(&mut db, "ocr.rerun", &args)?;
            let job = claim(&mut db)?.unwrap();
            finish(
                &mut db,
                &job,
                &Ok(("windows/en-US".into(), replacement.into(), [1; 32])),
            )?;
            let row = request(&mut db, "ocr.get", &args)?;
            assert_eq!(row["text"].as_str().unwrap_or_default(), replacement);
            assert_eq!(hits(&db)?, 0);
        }
        Ok(())
    }
    #[test]
    fn enhanced_requires_consent_and_preserves_windows_result_on_failure() -> Result<()> {
        let mut db = fixture()?;
        assert!(queue_enhanced(&db, 1).is_err());
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let initial = claim(&mut db)?.unwrap();
        assert!(!initial.enhanced);
        finish(&mut db, &initial, &result())?;
        queue_enhanced(&db, 1)?;
        let job = claim(&mut db)?.unwrap();
        assert!(job.enhanced);
        assert!(queue_enhanced(&db, 1).is_err());
        finish(&mut db, &job, &Err("enhanced"))?;
        assert_eq!(hits(&db)?, 1);
        Ok(())
    }

    #[test]
    fn search_prefix_masks_snippets_and_clear() -> Result<()> {
        let mut db = fixture()?;
        request(&mut db, "ocr.configure", &json!({"mode":"all"}))?;
        let job = claim(&mut db)?.unwrap();
        finish(
            &mut db,
            &job,
            &Ok((
                "windows/en-US".into(),
                "Invoice 2026\nPembayaran sudah diterima".into(),
                [1; 32],
            )),
        )?;
        let terms = json!({"terms":["INVO","unused","pemba"]});
        let page = search(&db, &terms)?;
        assert_eq!(page["hits"]["1"], 5);
        assert_eq!(page["previews"], json!([]));
        let quick = json!({"terms":["pembayaran","diter"],"preview":true});
        let results = search(&db, &quick)?;
        assert_eq!(results["previews"][0]["id"], 1);
        assert!(
            results["previews"][0]["snippet"]
                .as_str()
                .unwrap()
                .contains("diterima")
        );
        for term in ["*", "***", "\"", "OR", "NEAR(x)", "x\" OR invoice", "-"] {
            assert_eq!(search(&db, &json!({"terms":[term]}))?["hits"], json!({}));
        }
        assert!(search(&db, &json!({"terms":vec!["x";33]})).is_err());
        request(&mut db, "ocr.clear", &json!({}))?;
        assert_eq!(search(&db, &quick)?["hits"], json!({}));
        Ok(())
    }
}
