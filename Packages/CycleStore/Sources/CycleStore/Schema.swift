import GRDB

// The on-device schema (design.md, "Data Models > On device (SQLCipher)").
//
// Rules for changing it:
// - Never edit a migration that has shipped. Add a new one.
// - Migrations hold literal SQL and literal values, not values computed from
//   CycleCore types, so that a migration does the same thing whenever it runs.
//   SchemaTests check that every CycleCore case still fits the CHECK lists.
//
// Differences from the design's table, and why:
// - `tracker_def` has no `name` or `icon`. Those exist only for custom
//   trackers, which are deferred (Req 3.4). For a built-in tracker `id` is the
//   `BuiltinTracker` raw value, the same as `builtin_kind`.
// - `day_entry` holds only the bleed. A row exists exactly on bleed days, and
//   `has_bleed` is 1 on every row the store writes. Tracker values, medications
//   taken and notes have their own tables, keyed by day.
// - `settings.onboarding_completed_day` is a `LocalDay`, the type
//   `PauseOfferPolicy` reads, in place of the design's `onboarding_completed_at`.
// - `medication_item`, `note` and `circle_member` have a `position` column, so
//   lists load in a fixed order (the order items were added).
// - `delete_intent` is not here: it lives in a file outside this database
//   (task 6.10).
//
// Values: days are `LocalDay` integers. Enums are their CycleCore raw values.
// Booleans are 0 or 1. `tracker_value.value` is JSON whose shape depends on the
// tracker (see `TrackerValueCoding`). Dates are GRDB's default text format.
enum Schema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1", migrate: v1)
        migrator.registerMigration("v2", migrate: v2)
        migrator.registerMigration("v3", migrate: v3)
        migrator.registerMigration("v4", migrate: v4)
        migrator.registerMigration("v5", migrate: v5)
        migrator.registerMigration("v6", migrate: v6)
        migrator.registerMigration("v7", migrate: v7)
        migrator.registerMigration("v8", migrate: v8)
        migrator.registerMigration("v9", migrate: v9)
        migrator.registerMigration("v10", migrate: v10)
        return migrator
    }

    /// Every table the schema creates, for tests.
    static let tables = [
        "day_entry", "tracker_def", "tracker_value", "medication_item", "medication_taken",
        "note", "pause_span", "settings", "circle_member", "invite_local",
        "viewer_connection", "outbox", "grant_upload", "viewer_reminder",
    ]

    private static func v1(_ db: Database) throws {
        // Log data (Req 2, 3)

        try db.execute(sql: """
            CREATE TABLE day_entry (
                day INTEGER PRIMARY KEY,
                has_bleed INTEGER NOT NULL CHECK (has_bleed IN (0, 1)),
                bleed_flow TEXT CHECK (bleed_flow IN ('spotting', 'light', 'medium', 'heavy')),
                origin TEXT CHECK (origin IN ('user', 'onboarding')),
                updated_at TEXT NOT NULL,
                CHECK ((has_bleed = 1 AND origin IS NOT NULL)
                    OR (has_bleed = 0 AND bleed_flow IS NULL AND origin IS NULL))
            ) STRICT
            """)

        try db.execute(sql: """
            CREATE TABLE tracker_def (
                id TEXT PRIMARY KEY,
                builtin_kind TEXT NOT NULL UNIQUE,
                enabled INTEGER NOT NULL CHECK (enabled IN (0, 1))
            ) STRICT
            """)
        // Sex drive and sexual activity start off (Req 3.8); every other tracker starts on.
        try db.execute(sql: """
            INSERT INTO tracker_def (id, builtin_kind, enabled) VALUES
                ('flow', 'flow', 1),
                ('pain', 'pain', 1),
                ('mood', 'mood', 1),
                ('energy', 'energy', 1),
                ('sleep', 'sleep', 1),
                ('discharge', 'discharge', 1),
                ('sexDrive', 'sexDrive', 0),
                ('sexualActivity', 'sexualActivity', 0),
                ('medication', 'medication', 1),
                ('notes', 'notes', 1)
            """)

        // Pain, mood, energy, sleep, discharge, sex drive and sexual activity.
        // Flow is `day_entry.bleed_flow`, medication is `medication_taken` and
        // notes are `note`.
        try db.execute(sql: """
            CREATE TABLE tracker_value (
                tracker_id TEXT NOT NULL REFERENCES tracker_def(id),
                day INTEGER NOT NULL,
                value TEXT NOT NULL,
                PRIMARY KEY (tracker_id, day)
            ) STRICT
            """)
        try db.execute(sql: "CREATE INDEX tracker_value_day ON tracker_value(day)")

        try db.execute(sql: """
            CREATE TABLE medication_item (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                position INTEGER NOT NULL UNIQUE
            ) STRICT
            """)
        try db.execute(sql: """
            CREATE TABLE medication_taken (
                item_id TEXT NOT NULL REFERENCES medication_item(id) ON DELETE CASCADE,
                day INTEGER NOT NULL,
                PRIMARY KEY (item_id, day)
            ) STRICT
            """)
        try db.execute(sql: "CREATE INDEX medication_taken_day ON medication_taken(day)")

        try db.execute(sql: """
            CREATE TABLE note (
                id TEXT PRIMARY KEY,
                day INTEGER NOT NULL,
                text TEXT NOT NULL,
                shareable INTEGER NOT NULL DEFAULT 0 CHECK (shareable IN (0, 1)),
                position INTEGER NOT NULL UNIQUE
            ) STRICT
            """)
        try db.execute(sql: "CREATE INDEX note_day ON note(day, position)")

        try db.execute(sql: """
            CREATE TABLE pause_span (
                id INTEGER PRIMARY KEY,
                from_day INTEGER NOT NULL,
                to_day INTEGER
            ) STRICT
            """)
        // At most one open span: every open row has the same indexed value.
        try db.execute(sql: "CREATE UNIQUE INDEX pause_span_one_open ON pause_span(to_day IS NULL) WHERE to_day IS NULL")

        // Settings: one row. NULL `reminders` means `ReminderSettings()`.

        try db.execute(sql: """
            CREATE TABLE settings (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                period_word TEXT,
                name TEXT,
                pronouns TEXT,
                theme_id TEXT,
                typical_cycle_length INTEGER,
                reminders TEXT,
                offer_state TEXT NOT NULL DEFAULT 'neverShown' CHECK (offer_state IN ('neverShown', 'consumed')),
                app_lock_enabled INTEGER NOT NULL DEFAULT 0 CHECK (app_lock_enabled IN (0, 1)),
                biometrics_enabled INTEGER NOT NULL DEFAULT 0 CHECK (biometrics_enabled IN (0, 1)),
                onboarding_completed_day INTEGER,
                app_mode TEXT NOT NULL DEFAULT 'tracker' CHECK (app_mode IN ('tracker', 'viewerOnly'))
            ) STRICT
            """)
        try db.execute(sql: "INSERT INTO settings (id) VALUES (1)")

        // Sharing (Req 8). Labels and categories stay on this device only.

        try db.execute(sql: """
            CREATE TABLE circle_member (
                id TEXT PRIMARY KEY,
                label TEXT NOT NULL,
                grant_id TEXT UNIQUE,
                categories INTEGER NOT NULL DEFAULT 0,
                status TEXT NOT NULL CHECK (status IN ('invited', 'bound', 'active')),
                position INTEGER NOT NULL UNIQUE
            ) STRICT
            """)

        try db.execute(sql: """
            CREATE TABLE invite_local (
                invite_id TEXT PRIMARY KEY,
                token BLOB NOT NULL,
                code_hash BLOB NOT NULL,
                expires_at TEXT NOT NULL
            ) STRICT
            """)

        try db.execute(sql: """
            CREATE TABLE viewer_connection (
                connection_id TEXT PRIMARY KEY,
                grant_id TEXT NOT NULL UNIQUE,
                owner_display TEXT,
                cache_blob BLOB,
                last_synced_at TEXT,
                last_seq INTEGER
            ) STRICT
            """)

        // One pending upload per grant, so jobs coalesce (Req 12.2).
        try db.execute(sql: """
            CREATE TABLE outbox (
                grant_id TEXT PRIMARY KEY,
                reason TEXT NOT NULL,
                enqueued_at TEXT NOT NULL
            ) STRICT
            """)
    }

    /// The predicted range whose "later than usual" message the user hid on
    /// Today (design.md, prediction algorithm: "dismissible per range"). Both
    /// ends are set, or neither. Existing rows get NULL, so nothing is hidden.
    private static func v2(_ db: Database) throws {
        try db.execute(sql: "ALTER TABLE settings ADD COLUMN later_hidden_from INTEGER")
        try db.execute(sql: """
            ALTER TABLE settings ADD COLUMN later_hidden_to INTEGER
                CHECK ((later_hidden_to IS NULL) = (later_hidden_from IS NULL)
                    AND (later_hidden_to IS NULL OR later_hidden_to >= later_hidden_from))
            """)
    }

    /// The outbox and the Viewer's connections (task 6.8; see Outbox.swift and
    /// ViewerStore.swift).
    ///
    /// - `outbox.revision` counts the changes folded into the pending job. A
    ///   flush removes the job only if the revision it read is still the stored
    ///   one, so a change that arrives during an upload causes another upload.
    /// - `grant_upload` keeps, per grant, the last snapshot `seq` this device
    ///   used and the digest of the last projection the service accepted. The
    ///   seq is written before each upload and never goes down, so it keeps
    ///   increasing across relaunches. Rows are never deleted.
    /// - `viewer_connection.position`: connections load in the order they were
    ///   made, like the other lists. Rows that already exist keep their
    ///   insertion order.
    private static func v3(_ db: Database) throws {
        try db.execute(sql: "ALTER TABLE outbox ADD COLUMN revision INTEGER NOT NULL DEFAULT 1 CHECK (revision >= 1)")

        try db.execute(sql: """
            CREATE TABLE grant_upload (
                grant_id TEXT PRIMARY KEY,
                last_seq INTEGER NOT NULL CHECK (last_seq >= 0),
                uploaded_digest BLOB CHECK (uploaded_digest IS NULL OR length(uploaded_digest) = 32)
            ) STRICT
            """)

        try db.execute(sql: "ALTER TABLE viewer_connection ADD COLUMN position INTEGER NOT NULL DEFAULT 0")
        try db.execute(sql: "UPDATE viewer_connection SET position = rowid")
        try db.execute(sql: "CREATE UNIQUE INDEX viewer_connection_position ON viewer_connection(position)")
    }

    /// `invite_local` as design.md "Invite secrets" describes it: one row per
    /// open invite with `invite_id`, `role` and `member_id`, and no secrets and
    /// no expiry. The token and the code live in the Keychain item
    /// `invite.<invite id>` (see InviteSecrets.swift).
    ///
    /// - `invite_id` is upper-case UUID text, like every id in this database.
    /// - `member_id` is set exactly on the owner's rows: the `circle_member.id`
    ///   the invite is for. It is not a foreign key, so
    ///   removing a member never fails or deletes a row behind the invite
    ///   secret rules' back.
    ///
    /// The v1 table is dropped, not copied. No version wrote to it, and its
    /// rows could not be kept anyway: they have no role, and the token belongs
    /// in the Keychain, not in the database.
    private static func v4(_ db: Database) throws {
        try db.execute(sql: "DROP TABLE invite_local")
        try db.execute(sql: """
            CREATE TABLE invite_local (
                invite_id TEXT PRIMARY KEY,
                role TEXT NOT NULL CHECK (role IN ('owner', 'recipient')),
                member_id TEXT,
                CHECK ((role = 'owner') = (member_id IS NOT NULL))
            ) STRICT
            """)
    }

    /// `settings.stop_all_pending_since`: when a stop all sharing
    /// (`DELETE /grants`) was stored as sent but not yet answered `204`
    /// (design.md "Repeated writes"). `SyncClient` sets it before sending,
    /// clears it on `204`, and sends no approve while it is set. NULL, the
    /// value of existing rows, means none is pending.
    private static func v5(_ db: Database) throws {
        try db.execute(sql: "ALTER TABLE settings ADD COLUMN stop_all_pending_since TEXT")
    }

    /// `invite_local.redeem_accepted`: 1 once the recipient's redeem answered
    /// `204`, back to 0 when a poll drops the entered code (InviteSecrets.swift).
    /// At app open, only an invite whose redeem was accepted is polled; one
    /// whose redeem never reached the service is sent again instead, so a
    /// correct code is not dropped. Only a recipient's row can be 1. Existing
    /// rows get 0.
    private static func v6(_ db: Database) throws {
        try db.execute(sql: """
            ALTER TABLE invite_local ADD COLUMN redeem_accepted INTEGER NOT NULL DEFAULT 0
                CHECK (redeem_accepted IN (0, 1) AND (redeem_accepted = 0 OR role = 'recipient'))
            """)
    }

    /// `circle_member.grant_bind_mac`: the `bindMac` of the bind the member's
    /// `grant_id` was made for. The approval card makes a grant id once per
    /// bind and stores it here before the first approve is sent, so a retry
    /// after a lost response sends the same grant id and is an exact repeat
    /// (docs/end-of-cycle-checks.md, "A retried approve must reuse its grant
    /// id"). Set only with a grant id. Existing rows get NULL.
    private static func v7(_ db: Database) throws {
        try db.execute(sql: """
            ALTER TABLE circle_member ADD COLUMN grant_bind_mac BLOB
                CHECK (grant_bind_mac IS NULL OR (grant_id IS NOT NULL AND length(grant_bind_mac) = 32))
            """)
    }

    /// `settings.costume_last_pick`: the costume variant Shuffle picked at the
    /// last cold launch, as a theme id (docs/costume-launch/README.md,
    /// section 4). Kept beside `theme_id` in this encrypted table rather than
    /// in `UserDefaults`. With Shuffle stored, the launch picks a different
    /// costume and stores it here before any themed view draws. NULL, the
    /// value of the existing row, means no pick yet.
    private static func v8(_ db: Database) throws {
        try db.execute(sql: "ALTER TABLE settings ADD COLUMN costume_last_pick TEXT")
    }

    /// The trackers added at step 25e (Req 3.1, 3.8): symptoms, on by default,
    /// and physical activity, digestion and stool, and the pregnancy test, off.
    /// `tracker_value.tracker_id` references `tracker_def(id)`, so each needs
    /// its row before a value can be stored. Stores made before this migration
    /// get the trackers with these defaults. `INSERT OR IGNORE` keeps a row
    /// that already exists, and its switch.
    ///
    /// Written as v8 on the step 25e branch and renumbered v9 when main, whose
    /// v8 is the costume pick, was merged in on 26 November.
    ///
    /// Nothing else changes. Discharge, which now takes several choices, keeps
    /// its stored single values: `TrackerValueCoding` reads one as a one-item
    /// set.
    private static func v9(_ db: Database) throws {
        try db.execute(sql: """
            INSERT OR IGNORE INTO tracker_def (id, builtin_kind, enabled) VALUES
                ('symptoms', 'symptoms', 1),
                ('physicalActivity', 'physicalActivity', 0),
                ('digestion', 'digestion', 0),
                ('pregnancyTest', 'pregnancyTest', 0)
            """)
    }

    /// Step 25f: a Viewer's "expected soon" reminder about one owner, one row
    /// per connection at most (Req 10.7 to 10.11). A row exists only while
    /// the Viewer has chosen something; deleting the connection deletes it.
    private static func v10(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE viewer_reminder (
                connection_id TEXT PRIMARY KEY REFERENCES viewer_connection(connection_id) ON DELETE CASCADE,
                is_on INTEGER NOT NULL,
                days_before INTEGER NOT NULL,
                hour INTEGER NOT NULL,
                minute INTEGER NOT NULL,
                custom_text TEXT
            ) STRICT
            """)
    }
}
