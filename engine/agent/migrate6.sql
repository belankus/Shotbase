ALTER TABLE shots ADD COLUMN detected_app TEXT;
-- Older versions replaced these executable names with ambiguous display names.
UPDATE shots SET detected_app=app_name WHERE app_source='estimated'
 AND app_name NOT IN ('VS Code','Microsoft Edge','Google Chrome') COLLATE NOCASE;
CREATE TABLE app_names(source TEXT PRIMARY KEY, label TEXT NOT NULL);
PRAGMA user_version=6;
