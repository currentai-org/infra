#!/bin/sh
# Makes Otari's own login and database on a shared Postgres server. Runs before each sync and changes nothing the
# second time, except that it sets the password again, so a new one from AWS Secrets Manager takes effect.
set -eu
psql -q -v ON_ERROR_STOP=1 -v name="$OTARI_DB_NAME" -v role="$OTARI_DB_USER" <<'SQL'
\getenv pw OTARI_DB_PASSWORD
SELECT format('CREATE ROLE %I LOGIN', :'role') WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'role') \gexec
ALTER ROLE :"role" PASSWORD :'pw';
-- The admin of a managed server isn't a superuser: it has to be in the role to give it a database.
GRANT :"role" TO CURRENT_USER;
SELECT format('CREATE DATABASE %I OWNER %I', :'name', :'role') WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'name') \gexec
-- By default every login on the server may open every database.
REVOKE ALL ON DATABASE :"name" FROM PUBLIC;
SQL
echo "database $OTARI_DB_NAME and its login are ready"
