-- Runs automatically the first time the container starts (empty volume).
-- Deliberately has NO secondary indexes: finding and fixing that is the exercise.

CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE TABLE customers (
    id             BIGSERIAL      PRIMARY KEY,
    email          VARCHAR(255)   NOT NULL,
    first_name     VARCHAR(100)   NOT NULL,
    last_name      VARCHAR(100)   NOT NULL,
    city           VARCHAR(100)   NOT NULL,
    country        VARCHAR(100)   NOT NULL,
    status         VARCHAR(20)    NOT NULL,
    signup_date    DATE           NOT NULL,
    lifetime_value NUMERIC(12, 2) NOT NULL DEFAULT 0,
    created_at     TIMESTAMPTZ    NOT NULL DEFAULT now()
);
