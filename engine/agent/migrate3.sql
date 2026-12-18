CREATE TABLE collections (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT NOT NULL,
    name_key TEXT NOT NULL UNIQUE
);
CREATE TABLE collection_shots (
    collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
    shot_id INTEGER NOT NULL REFERENCES shots(id) ON DELETE CASCADE,
    PRIMARY KEY (collection_id, shot_id)
);
CREATE INDEX collections_by_shot ON collection_shots(shot_id);
PRAGMA user_version=3;
