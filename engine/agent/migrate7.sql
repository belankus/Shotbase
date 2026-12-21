ALTER TABLE settings ADD COLUMN ocr_mode TEXT NOT NULL DEFAULT 'off'
 CHECK(ocr_mode IN ('off','new','all'));
CREATE TABLE ocr_jobs(
 job INTEGER PRIMARY KEY AUTOINCREMENT,
 shot INTEGER NOT NULL UNIQUE REFERENCES shots(id) ON DELETE CASCADE,
 status TEXT NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','processing','indexed','empty','failed')),
 engine TEXT, processed INTEGER, error TEXT
);
CREATE INDEX ocr_pending ON ocr_jobs(status,shot DESC);
CREATE VIRTUAL TABLE ocr_text USING fts5(body);
CREATE TRIGGER ocr_purge AFTER DELETE ON ocr_jobs BEGIN
 DELETE FROM ocr_text WHERE rowid=OLD.shot;
END;
CREATE TRIGGER ocr_new AFTER INSERT ON shots
 WHEN NEW.valid=1 AND (SELECT ocr_mode FROM settings)!='off' BEGIN
 INSERT INTO ocr_jobs(shot) VALUES(NEW.id);
END;
CREATE TRIGGER ocr_changed AFTER UPDATE OF stamp,identity,valid ON shots
 WHEN OLD.stamp!=NEW.stamp OR OLD.identity!=NEW.identity OR OLD.valid!=NEW.valid BEGIN
 DELETE FROM ocr_jobs WHERE shot=OLD.id;
 INSERT INTO ocr_jobs(shot) SELECT NEW.id
 WHERE NEW.valid=1 AND (SELECT ocr_mode FROM settings)!='off';
END;
PRAGMA user_version=7;
