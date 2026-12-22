set -eu
# The Postgres network policy refuses a new pod until its IP has been synced into the policy
until pg_isready -q; do sleep 2; done

# own <role> <database>...: the role exists, can log in, and owns those databases and everything in them
own() {
  role=$1; shift
  APP_PASSWORD=$(cat "/passwords/$role") psql -v ON_ERROR_STOP=1 -v role="$role" -qX <<'SQL'
\getenv pw APP_PASSWORD
SELECT format('CREATE ROLE %I', :'role') WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'role')\gexec
ALTER ROLE :"role" WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'pw';
SQL
  for db in "$@"; do
    psql -v ON_ERROR_STOP=1 -v role="$role" -v db="$db" -qX <<'SQL'
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'role') WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'db')\gexec
ALTER DATABASE :"db" OWNER TO :"role";
REVOKE CONNECT, TEMPORARY ON DATABASE :"db" FROM PUBLIC;
SQL
    # Tables first: a serial or identity sequence follows its table and refuses to move on its own.
    # Members of an extension stay with postgres.
    psql -v ON_ERROR_STOP=1 -v role="$role" -d "$db" -qAtX <<'SQL'
SELECT format('ALTER TABLE %I.%I OWNER TO %I', n.nspname, c.relname, :'role')
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname !~ '^pg_|^information_schema$' AND c.relkind IN ('r', 'p', 'v', 'm')
   AND pg_get_userbyid(c.relowner) = 'postgres'
   AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid = 'pg_class'::regclass AND d.objid = c.oid AND d.deptype = 'e')\gexec
SELECT format('ALTER SEQUENCE %I.%I OWNER TO %I', n.nspname, c.relname, :'role')
  FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
 WHERE n.nspname !~ '^pg_|^information_schema$' AND c.relkind = 'S' AND pg_get_userbyid(c.relowner) = 'postgres'\gexec
SQL
    left=$(psql -v ON_ERROR_STOP=1 -d "$db" -qAtX -c "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND c.relkind IN ('r','p','S') AND pg_get_userbyid(c.relowner) = 'postgres'")
    echo "$db belongs to $role ($left objects still with postgres)"
  done
}
