-- Creates the login of agentregistry and gives it what its server needs. Run it
-- with psql as a database administrator, in one transaction, with the variable
-- registry_password set. Safe to run again.

SELECT 'CREATE ROLE agentregistry LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE'
 WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'agentregistry')
\gexec

-- The server keeps up to 30 connections, whatever its connection string says.
-- The smallest Azure server has 35 for everyone, kagent and Substrate included.
-- It needs 9 to start: with 10, two servers do not run side by side.
ALTER ROLE agentregistry LOGIN PASSWORD :'registry_password' CONNECTION LIMIT 10;

-- CREATE: the migrations start with CREATE SCHEMA IF NOT EXISTS, which needs it
-- even when the schema exists.
GRANT CONNECT, CREATE ON DATABASE agentregistry TO agentregistry;

-- Without the right to grant, GRANT only warns.
DO $check$
BEGIN
    IF NOT has_database_privilege('agentregistry', 'agentregistry', 'CREATE') THEN
        RAISE EXCEPTION 'role agentregistry did not get CREATE on database agentregistry';
    END IF;
END
$check$;
