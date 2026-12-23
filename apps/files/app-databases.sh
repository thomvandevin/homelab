set -eu
# The Postgres network policy refuses a new pod until its IP has been synced into the policy
until pg_isready -q; do sleep 2; done

# login <role> [BYPASSRLS]: the role exists and can log in with its password
login() {
  APP_PASSWORD=$(cat "/passwords/$1") psql -v ON_ERROR_STOP=1 -v role="$1" -v rls="${2:-NOBYPASSRLS}" -qX <<'SQL'
\getenv pw APP_PASSWORD
SELECT format('CREATE ROLE %I', :'role') WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'role')\gexec
ALTER ROLE :"role" WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE :rls PASSWORD :'pw';
SQL
}

# own <role> <database>...: the role can log in, and owns those databases and everything in them
own() {
  role=$1; shift
  login "$role"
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

# reads <role> <database> <owner>: the role reads the public schema, tables the owner adds later included
reads() {
  psql -v ON_ERROR_STOP=1 -v role="$1" -v db="$2" -v owner="$3" -d "$2" -qX <<'SQL'
GRANT CONNECT ON DATABASE :"db" TO :"role";
GRANT USAGE ON SCHEMA public TO :"role";
GRANT SELECT ON ALL TABLES IN SCHEMA public TO :"role";
GRANT SELECT ON ALL SEQUENCES IN SCHEMA public TO :"role";
ALTER DEFAULT PRIVILEGES FOR ROLE :"owner" IN SCHEMA public GRANT SELECT ON TABLES TO :"role";
ALTER DEFAULT PRIVILEGES FOR ROLE :"owner" IN SCHEMA public GRANT SELECT ON SEQUENCES TO :"role";
SQL
  echo "$1 reads $2"
}
