#!/usr/bin/env bash
set -euo pipefail

# User needs to either set these in docker-compose environment
# or else run wrapped in netdisco-env

: "${PGDATABASE:=${NETDISCO_DB_NAME:=netdisco}}"
: "${PGHOST:=${NETDISCO_DB_HOST:=netdisco-postgresql}}"
: "${PGPORT:=${NETDISCO_DB_PORT:=5432}}"
: "${PGUSER:=${NETDISCO_DB_USER:=netdisco}}"
: "${PGPASSWORD:=${NETDISCO_DB_PASS:=netdisco}}"

# netdisco-db-deploy reads these from the environment; running as postgres it
# finds no deployment.yml, and an unset name gives it an empty dbname
export PGDATABASE PGHOST PGPORT PGUSER PGPASSWORD \
  NETDISCO_DB_NAME NETDISCO_DB_HOST NETDISCO_DB_PORT NETDISCO_DB_USER NETDISCO_DB_PASS

# a user is made at the first start if one is named here, or with no_auth: true,
# when everyone is the user "guest". otherwise the first user is made with
# netdisco-do (see below)
# (asked of Netdisco, so that this agrees with it on what counts as true)
NO_AUTH="$(perl -e 'use App::Netdisco; use Dancer ":script"; print setting("no_auth") ? 1 : 0' 2>/dev/null || true)"
if [ -n "${NETDISCO_ADMIN_USER:-}" ] || [ "${NO_AUTH}" = "1" ]; then
  MAKE_ADMIN_USER=1
else
  MAKE_ADMIN_USER=0
fi
: "${NETDISCO_ADMIN_USER:=guest}"

export COL='\033[0;35m'
export NC='\033[0m'

psql=( psql -X -v ON_ERROR_STOP=0 -v ON_ERROR_ROLLBACK=on )

if [ -z $("${psql[@]}" -Atc "SELECT to_regclass('device')") ] \
  || [ -z $("${psql[@]}" -Atc "SELECT ip FROM device LIMIT 1") ]; then
  # docker-compose.yml sets the version, and the search for an older data
  # directory needs it
  if [ -z "${NETDISCO_CURRENT_PG_VERSION:-}" ]; then
    echo >&2 -e "${COL}netdisco-updatedb: NETDISCO_CURRENT_PG_VERSION is not set, so no older data directory is looked for${NC}"
  fi
  TEST_TO=$((${NETDISCO_CURRENT_PG_VERSION:-0} - 1))

  if [ 13 -le $TEST_TO ]; then
    echo >&2 -e "${COL}netdisco-updatedb: finding upgrade candidate${NC}"

    for ((VER=$TEST_TO;VER>=13;VER--)); do
      if [ $VER -eq 13 ]; then
        ROOT="/var/lib/pgversions/pg13"
      else
        ROOT="/var/lib/pgversions/new/${VER}/docker"
      fi
      echo >&2 -e "${COL}netdisco-updatedb: checking pg ${VER} datadir${NC}"

      if [ -f "${ROOT}/NETDISCO_UPGRADED" ]; then
        echo >&2 -e "${COL}netdisco-updatedb: pg ${VER} already migrated${NC}"
        break

      else
        if [ -f "${ROOT}/PG_VERSION" ]; then
          echo >&2 -e "${COL}netdisco-updatedb: found candidate pg version ${VER} to upgrade${NC}"
	        DATE=$(date '+%Y-%m-%d-%H:%M:%S')

          echo >&2 -e "${COL}netdisco-updatedb: making backup of db v${VER}${NC}"
          PGHOST= PGPORT= "pg_dump" --port=50432 --host=netdisco-postgresql-${VER} \
            -F c -x -f ${ROOT}/netdisco-db-$DATE.dump ${PGDATABASE}

          echo >&2 -e "${COL}netdisco-updatedb: making backup of db v${NETDISCO_CURRENT_PG_VERSION}${NC}"
          pg_dump -F c -x -f /var/lib/pgversions/new/${NETDISCO_CURRENT_PG_VERSION}/docker/netdisco-db-$DATE.dump ${PGDATABASE}

          echo >&2 -e "${COL}netdisco-updatedb: reinitialising and copying data${NC}"
          "${psql[@]}" -c "DROP OWNED BY ${PGUSER};"
	        pg_restore -c -d ${PGDATABASE} -x -1 -O --if-exists ${ROOT}/netdisco-db-$DATE.dump

          echo >&2 -e "${COL}netdisco-updatedb: signalling old pg version ${VER} to shutdown${NC}"
          touch "${ROOT}/NETDISCO_UPGRADED"
          break
        fi
      fi
    done
  fi
fi

echo >&2 -e "${COL}netdisco-updatedb: bringing schema up-to-date${NC}"
export NETDISCO_DB_DEPLOY_CONTAINER=1

# split on whitespace on purpose: the setting holds options such as "--force-step 57"
# which must reach netdisco-db-deploy as separate arguments
read -r -a DEPLOY_WORDS <<< "${NETDISCO_DB_DEPLOY_ARGS:-}"

DEPLOY_ARGS=()
RUN_CHECK=0
for WORD in ${DEPLOY_WORDS[@]+"${DEPLOY_WORDS[@]}"}; do
  if [ "${WORD}" = "--check" ]; then
    RUN_CHECK=1
  else
    DEPLOY_ARGS+=("${WORD}")
  fi
done

# a non-zero exit stops this script (set -e) and so the whole stack start
/home/netdisco/bin/netdisco-db-deploy ${DEPLOY_ARGS[@]+"${DEPLOY_ARGS[@]}"}

# after the upgrade, because the check refuses a database at another version
if [ "${RUN_CHECK}" -eq 1 ]; then
  /home/netdisco/bin/netdisco-db-deploy --check || true
fi
echo >&2 -e "${COL}netdisco-updatedb: schema is up-to-date${NC}"

echo >&2 -e "${COL}netdisco-updatedb: importing OUI${NC}"
"${psql[@]}" -f /var/lib/postgresql/netdisco-sql/netdisco-lookup-tables.sql

echo >&2 -e "${COL}netdisco-updatedb: adding admin user if required and none exists${NC}"
# (YES unless set, as docker-compose.yml has it)
if [ "${DEPLOY_ADMIN_USER:-YES}" != "NO" ] && [ -z "$("${psql[@]}" -Atc "SELECT 1 FROM users WHERE admin LIMIT 1")" ]; then
  if [ "${MAKE_ADMIN_USER}" -eq 1 ]; then
    # on stdin, where psql quotes the name. a user of that name is left as it is
    MADE="$("${psql[@]}" -At -v ON_ERROR_STOP=1 -v admin_user="${NETDISCO_ADMIN_USER}" <<'SQL'
INSERT INTO users (username, port_control, admin) VALUES (:'admin_user', true, true)
  ON CONFLICT (username) DO NOTHING RETURNING 1;
SQL
)"
    # the name is printed apart from the colors, as echo -e would read a backslash in it
    if [ "${MADE%%$'\n'*}" != "1" ]; then
      echo >&2 -e "${COL}netdisco-updatedb: there is no admin user, and this user exists and is not one:${NC}"
      printf >&2 '  %s\n' "${NETDISCO_ADMIN_USER}"
    elif [ "${NO_AUTH}" != "1" ]; then
      echo >&2 -e "${COL}netdisco-updatedb: the new admin user has no password yet. To set one and see it,${NC}"
      echo >&2 -e "${COL}netdisco-updatedb: run in the backend container:${NC}"
      printf >&2 '  netdisco-do password -e %q\n' "${NETDISCO_ADMIN_USER}"
    fi
  else
    echo >&2 -e "${COL}netdisco-updatedb: there is no admin user yet. To make one and see its password,${NC}"
    echo >&2 -e "${COL}netdisco-updatedb: run in the backend container: netdisco-do password -e admin -p admin${NC}"
  fi
fi

echo >&2 -e "${COL}netdisco-updatedb: adding session key if none exists or it is in the older format${NC}"
# a key in the older, 32 character format is replaced, and everyone logs in again.
# (on stdin, to keep it out of the process list)
SESSION_KEY="$(head -c 32 /dev/urandom | od -An -v -tx1 | tr -d ' \n')"
if [ "${#SESSION_KEY}" -ne 64 ]; then
  echo >&2 -e "${COL}netdisco-updatedb: could not make a session key${NC}"
  exit 1
fi
"${psql[@]}" -v ON_ERROR_STOP=1 <<SQL
INSERT INTO sessions (id, a_session) VALUES ('dancer_session_cookie_key', '${SESSION_KEY}')
  ON CONFLICT (id) DO UPDATE SET a_session = EXCLUDED.a_session
  WHERE sessions.a_session ~ '^[0-9a-f]{32}\$';
SQL
unset SESSION_KEY

echo >&2 -e "${COL}netdisco-updatedb: queueing stats job${NC}"
"${psql[@]}" -c "INSERT INTO admin (action, status) VALUES ('stats', 'queued')"
