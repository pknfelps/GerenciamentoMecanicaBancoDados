-- Run as the RDS administrator from the legacy database. Serialize retries
-- and keep a newly created database closed until its ACL is committed.
SELECT pg_advisory_lock(7401, hashtext(:'service_database'));

SELECT NOT EXISTS (
    SELECT 1 FROM pg_database WHERE datname = :'service_database'
) AS create_service_database
\gset
\if :create_service_database
    CREATE DATABASE :"service_database" TEMPLATE template0 ALLOW_CONNECTIONS false;
\endif

BEGIN;

SELECT format(
    'CREATE ROLE %I NOLOGIN NOINHERIT NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOBYPASSRLS',
    name
)
FROM (VALUES (:'init_user'), (:'app_user')) AS roles(name)
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = name)
\gexec

-- RDS administrators cannot reset all privileged attributes on a role.
SELECT NOT EXISTS (
    SELECT 1
    FROM pg_roles AS role
    WHERE role.rolname IN (:'init_user', :'app_user')
      AND (
          role.rolsuper OR role.rolcreatedb OR role.rolcreaterole
          OR role.rolreplication OR role.rolbypassrls
          OR EXISTS (SELECT 1 FROM pg_auth_members WHERE member = role.oid)
      )
) AS service_roles_are_restricted
\gset
\if :service_roles_are_restricted
\else
    DO $$ BEGIN RAISE EXCEPTION 'Existing service roles have administrative privileges or memberships'; END $$;
\endif

ALTER ROLE :"init_user" WITH LOGIN NOINHERIT;
ALTER ROLE :"app_user" WITH LOGIN NOINHERIT;
SET LOCAL password_encryption = 'scram-sha-256';
\password :init_user
\password :app_user

REVOKE ALL PRIVILEGES ON DATABASE :"service_database" FROM PUBLIC;
REVOKE ALL PRIVILEGES ON DATABASE :"service_database" FROM :"init_user", :"app_user";
GRANT CONNECT ON DATABASE :"service_database" TO :"init_user", :"app_user";
ALTER DATABASE :"service_database" ALLOW_CONNECTIONS true;

COMMIT;
