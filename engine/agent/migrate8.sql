ALTER TABLE settings ADD COLUMN ocr_paused INTEGER NOT NULL DEFAULT 0;
ALTER TABLE settings ADD COLUMN ocr_idle_only INTEGER NOT NULL DEFAULT 1;
ALTER TABLE settings ADD COLUMN ocr_pause_battery INTEGER NOT NULL DEFAULT 1;
-- Lower numbers run first. Treat legacy pending work as bulk in all mode.
ALTER TABLE ocr_jobs ADD COLUMN priority INTEGER NOT NULL DEFAULT 0;
UPDATE ocr_jobs SET priority=2 WHERE (SELECT ocr_mode FROM settings)='all';
ALTER TABLE ocr_jobs ADD COLUMN digest BLOB;
ALTER TABLE ocr_jobs ADD COLUMN verified INTEGER NOT NULL DEFAULT 0;
DROP INDEX ocr_pending;
CREATE INDEX ocr_pending ON ocr_jobs(status,priority,shot DESC);
DROP TRIGGER ocr_changed;
CREATE TRIGGER ocr_changed AFTER UPDATE OF stamp,identity,valid ON shots
 WHEN OLD.stamp!=NEW.stamp OR OLD.identity!=NEW.identity OR OLD.valid!=NEW.valid BEGIN
 DELETE FROM ocr_jobs WHERE shot=OLD.id AND (verified=0 OR NEW.valid=0);
 INSERT OR IGNORE INTO ocr_jobs(shot) SELECT NEW.id
 WHERE NEW.valid=1 AND (SELECT ocr_mode FROM settings)!='off'
 AND NOT EXISTS(SELECT 1 FROM ocr_jobs WHERE shot=NEW.id);
END;
PRAGMA user_version=8;
