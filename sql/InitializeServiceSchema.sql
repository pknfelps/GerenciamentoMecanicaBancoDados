\ir Init.sql
\ir GrantApplicationAccess.sql

-- InitializeDatabase.sql records the schema and grants together in its transaction.
CREATE TABLE schema_initialization (
    version        TEXT PRIMARY KEY,
    sha256         TEXT NOT NULL CHECK (sha256 ~ '^[0-9a-f]{64}$'),
    initialized_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
