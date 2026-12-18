ALTER TABLE settings ADD COLUMN context_enabled INTEGER NOT NULL DEFAULT 0;
ALTER TABLE settings ADD COLUMN excluded_apps TEXT NOT NULL DEFAULT '';
ALTER TABLE shots ADD COLUMN app_name TEXT;
ALTER TABLE shots ADD COLUMN app_source TEXT NOT NULL DEFAULT 'unknown'
 CHECK(app_source IN ('unknown','manual','estimated','cleared'));
PRAGMA user_version=4;
