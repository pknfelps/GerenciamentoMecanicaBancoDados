-- Run as the RDS administrator while connected to the new service database.
REVOKE ALL PRIVILEGES ON SCHEMA public FROM PUBLIC;
GRANT USAGE, CREATE ON SCHEMA public TO :"init_user";
GRANT USAGE ON SCHEMA public TO :"app_user";
