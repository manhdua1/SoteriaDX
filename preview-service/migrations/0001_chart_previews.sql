CREATE TABLE chart_previews (
  sheet_id TEXT PRIMARY KEY NOT NULL CHECK (
    length(sheet_id) = 15 AND substr(sheet_id, 1, 5) = 'dsht_'
    AND substr(sheet_id, 6) NOT GLOB '*[^23456789abcdefghjkmnpqrstvwxyz]*'
    AND instr(sheet_id, char(0)) = 0
  ),
  simai TEXT NOT NULL CHECK (length(simai) > 0),
  initial_bpm REAL NOT NULL CHECK (initial_bpm > 0 AND initial_bpm <= 1.7976931348623157e308),
  offset_ms INTEGER NOT NULL CHECK (offset_ms BETWEEN -9007199254740991 AND 9007199254740991),
  checksum TEXT NOT NULL CHECK (length(checksum) > 0),
  updated_at TEXT NOT NULL CHECK (length(updated_at) > 0),
  active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1))
) STRICT;

CREATE TABLE preview_state (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  revision INTEGER NOT NULL CHECK (revision BETWEEN 0 AND 9007199254740991)
) STRICT;

INSERT INTO preview_state (id, revision) VALUES (1, 0);

-- A payload-free index of active sheets; versions come from the global counter.
CREATE TABLE active_preview_versions (
  sheet_id TEXT PRIMARY KEY NOT NULL,
  version INTEGER NOT NULL
) STRICT, WITHOUT ROWID;

CREATE TRIGGER chart_previews_immutable_sheet_id
BEFORE UPDATE ON chart_previews
WHEN OLD.sheet_id <> NEW.sheet_id
BEGIN
  SELECT RAISE(ABORT, 'sheet_id is immutable');
END;

CREATE TRIGGER chart_previews_after_insert
AFTER INSERT ON chart_previews
BEGIN
  UPDATE preview_state SET revision = revision + 1 WHERE id = 1;
  DELETE FROM active_preview_versions WHERE sheet_id = NEW.sheet_id;
  INSERT INTO active_preview_versions (sheet_id, version)
    SELECT NEW.sheet_id, revision FROM preview_state WHERE id = 1 AND NEW.active = 1;
END;

CREATE TRIGGER chart_previews_after_update
AFTER UPDATE ON chart_previews
BEGIN
  UPDATE preview_state SET revision = revision + 1 WHERE id = 1;
  DELETE FROM active_preview_versions WHERE sheet_id = NEW.sheet_id;
  INSERT INTO active_preview_versions (sheet_id, version)
    SELECT NEW.sheet_id, revision FROM preview_state WHERE id = 1 AND NEW.active = 1;
END;

CREATE TRIGGER chart_previews_after_delete
AFTER DELETE ON chart_previews
BEGIN
  UPDATE preview_state SET revision = revision + 1 WHERE id = 1;
  DELETE FROM active_preview_versions WHERE sheet_id = OLD.sheet_id;
END;