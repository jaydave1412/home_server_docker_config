#!/usr/bin/env bash
#
# Idempotently provision the roles and databases managed by this Compose stack.
# This runs as the Postgres administrative role, never as n8n.
#
set -Eeuo pipefail

: "${N8N_DB_NAME:?N8N_DB_NAME is required}"
: "${N8N_DB_USER:?N8N_DB_USER is required}"
: "${N8N_DB_PASSWORD:?N8N_DB_PASSWORD is required}"
: "${WAHA_DB_USER:?WAHA_DB_USER is required}"
: "${WAHA_DB_PASSWORD:?WAHA_DB_PASSWORD is required}"
: "${POSTGRES_BACKUP_USER:?POSTGRES_BACKUP_USER is required}"
: "${POSTGRES_BACKUP_PASSWORD:?POSTGRES_BACKUP_PASSWORD is required}"

psql --no-psqlrc --set=ON_ERROR_STOP=1 --dbname=postgres <<'SQL'
\getenv n8n_db N8N_DB_NAME
\getenv n8n_user N8N_DB_USER
\getenv n8n_password N8N_DB_PASSWORD
\getenv waha_user WAHA_DB_USER
\getenv waha_password WAHA_DB_PASSWORD
\getenv backup_user POSTGRES_BACKUP_USER
\getenv backup_password POSTGRES_BACKUP_PASSWORD

-- Roles are kept unprivileged. CREATE ROLE is skipped if the role exists,
-- while ALTER ROLE keeps the passwords in sync with the deployment config.
SELECT format('CREATE ROLE %I LOGIN', :'n8n_user')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'n8n_user') \gexec
SELECT format(
  'ALTER ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD %L',
  :'n8n_user', :'n8n_password'
) \gexec

-- WAHA's PostgreSQL session storage creates and drops one database per
-- session (plus a shared configuration database), so this role needs
-- CREATEDB. It remains an otherwise unprivileged application role.
SELECT format('CREATE ROLE %I LOGIN', :'waha_user')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'waha_user') \gexec
SELECT format(
  'ALTER ROLE %I LOGIN NOSUPERUSER CREATEDB NOCREATEROLE PASSWORD %L',
  :'waha_user', :'waha_password'
) \gexec

SELECT format('CREATE ROLE %I LOGIN', :'backup_user')
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'backup_user') \gexec
SELECT format(
  'ALTER ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE BYPASSRLS PASSWORD %L',
  :'backup_user', :'backup_password'
) \gexec

-- pg_read_all_data is a predefined role. It grants read-only data access to
-- tables, views and sequences in every database, including future objects.
-- BYPASSRLS ensures row-level security cannot make a backup silently omit
-- rows. The role remains read-only and is not a superuser.
SELECT format('GRANT pg_read_all_data TO %I', :'backup_user') \gexec

SELECT format('GRANT CONNECT ON DATABASE postgres TO %I', :'waha_user') \gexec

SELECT format('CREATE DATABASE %I OWNER %I', :'n8n_db', :'n8n_user')
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'n8n_db') \gexec

-- CONNECT is granted explicitly. Future databases normally inherit the default
-- PUBLIC CONNECT privilege; grant it explicitly if that is revoked.
SELECT format('GRANT CONNECT ON DATABASE %I TO %I', :'n8n_db', :'backup_user') \gexec
SQL
