#!/bin/bash
# Make Dovecot load each optional module the packages ship, with one
# throwaway Dovecot instance per module.
#
#   verify/modules.sh
#
# Run as root after verify/install.sh, in a container of its own. Each case
# starts Dovecot with its own config, makes it use the module, and checks that
# a Dovecot process loaded a library from the module's package. SQLite and Lua
# also log a user in. MySQL, PostgreSQL and LDAP have no server here, so those
# cases only show that the module loads.

set -u -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=$(rpm -q --qf '%{version}' dovecot)

# The part of the config every case shares. Each case gets its own base_dir
# and log, so one case's leftovers can't affect the next.
base_conf() { # case
	cat <<EOF
dovecot_config_version = $VERSION
dovecot_storage_version = $VERSION
base_dir = /run/dovecot-$1
log_path = /var/log/dovecot-$1.log
listen = 127.0.0.1
ssl = no

mail_driver = maildir
mail_home = /var/vmail/%{user}
mail_path = ~/Maildir
mail_uid = vmail
mail_gid = vmail
first_valid_uid = 500

passdb testfile {
  driver = passwd-file
  passwd_file_path = /etc/dovecot/test-users
}
userdb testfile {
  driver = passwd-file
  passwd_file_path = /etc/dovecot/test-users
}
EOF
}

# Every doveadm call has a time limit, so a hung lookup fails its case
# instead of the whole job.
da() { timeout 20 doveadm "$@"; }

# Start the instance and wait until it logs in the passwd-file user.
start() { # case conf
	timeout 20 dovecot -c "$2" || return 1
	for _ in $(seq 1 10); do
		da -c "$2" auth test test@example.com testpass >/dev/null 2>&1 && return 0
		sleep 1
	done
	echo "dovecot-$1 never answered a login"
	da -c "$2" auth test test@example.com testpass
	return 1
}

stop() { # case conf
	local pid
	pid=$(cat "/run/dovecot-$1/master.pid" 2>/dev/null) || return 0
	da -c "$2" stop || kill "$pid"
	for _ in $(seq 1 30); do
		kill -0 "$pid" 2>/dev/null || return 0
		sleep 1
	done
	echo "dovecot-$1 did not stop; killing it"
	kill -9 "$pid"
}

# Succeeds when a running process has mapped a library from the package.
mapped() { # package
	local f
	while read -r f; do
		if grep -qsF "$f" /proc/[0-9]*/maps; then
			echo "loaded from $1: $f"
			return 0
		fi
	done < <(rpm -ql "$1" | grep -E '\.so(\.[0-9]+)*$')
	echo "no process loaded a library from $1"
	return 1
}

# The passdb chain reaches the module's passdb only for a user the
# passwd-file passdb doesn't know. Without a server, the lookup fails, and
# only the loading matters.
lookup_unknown() { # conf
	da -c "$1" auth test nosuch@example.com nopass || true
}

failed=()

run_case() { # case package body-function
	local case=$1 pkg=$2 body=$3 conf=/etc/dovecot/verify-$1.conf
	echo "=== $case ($pkg) ==="
	{
		base_conf "$case"
		"conf_$case"
	} >"$conf"
	if ! timeout 20 doveconf -c "$conf" -n; then
		failed+=("$case: config refused")
		return
	fi
	if start "$case" "$conf" && "$body" "$conf" "$pkg"; then
		echo "--- $case: ok"
	else
		failed+=("$case")
		echo "--- $case: FAILED. Its log:"
		cat "/var/log/dovecot-$case.log"
	fi
	stop "$case" "$conf"
}

conf_sqlite() {
	cat <<'EOF'
sql_driver = sqlite
sqlite_path = /etc/dovecot/verify.sqlite
passdb sql {
  driver = sql
  query = SELECT password FROM users WHERE username = '%{user}'
}
EOF
}
test_sqlite() { # conf package
	da -c "$1" auth test sqlite@example.com sqlitepass && mapped "$2"
}

conf_mysql() {
	cat <<'EOF'
sql_driver = mysql
mysql 127.0.0.1 {
}
passdb sql {
  driver = sql
  query = SELECT password FROM users WHERE username = '%{user}'
}
EOF
}
conf_pgsql() {
	cat <<'EOF'
sql_driver = pgsql
pgsql 127.0.0.1 {
  parameters {
    dbname = verify
    user = verify
  }
}
passdb sql {
  driver = sql
  query = SELECT password FROM users WHERE username = '%{user}'
}
EOF
}
conf_ldap() {
	cat <<'EOF'
ldap_uris = ldap://127.0.0.1
ldap_base = dc=example,dc=com
passdb ldap {
  driver = ldap
}
EOF
}
test_unreachable() { # conf package
	lookup_unknown "$1"
	mapped "$2"
}

conf_lua() {
	cat <<'EOF'
passdb lua {
  driver = lua
  lua_file = /etc/dovecot/verify-auth.lua
}
EOF
}
test_lua() { # conf package
	da -c "$1" auth test lua@example.com luapass && mapped "$2"
}

# GSSAPI is an auth mechanism, loaded when the auth process starts. A login
# needs a Kerberos server, so only the loading is checked.
conf_gssapi() {
	echo 'auth_mechanisms = plain gssapi'
}
test_gssapi() { # conf package
	mapped "$2"
}

# Solr is a mail plugin, loaded by every mail process. doveadm is one, and
# exits when done, so its debug log shows what it loaded.
conf_solr() {
	cat <<'EOF'
mail_plugins {
  fts = yes
  fts_solr = yes
}
fts solr {
  url = http://127.0.0.1:8983/solr/dovecot/
}
language en {
  language_default = yes
}
EOF
}
test_solr() { # conf package
	local out f
	out=$(da -D -c "$1" mailbox list -u test@example.com 2>&1) || {
		echo "$out" | tail -20
		return 1
	}
	while read -r f; do
		if grep -qF "$f" <<<"$out"; then
			echo "loaded from $2: $f"
			return 0
		fi
	done < <(rpm -ql "$2" | grep -E '\.so$')
	echo "doveadm did not load a library from $2. Its debug log:"
	grep -i module <<<"$out" | tail -20
	return 1
}

sqlite3 /etc/dovecot/verify.sqlite \
	"CREATE TABLE users (username TEXT PRIMARY KEY, password TEXT);
	 INSERT INTO users VALUES ('sqlite@example.com', '{PLAIN}sqlitepass');"
chmod 0644 /etc/dovecot/verify.sqlite
install -m 0644 "$HERE/auth.lua" /etc/dovecot/verify-auth.lua

run_case sqlite dovecot-sqlite test_sqlite
run_case mysql dovecot-mysql test_unreachable
run_case pgsql dovecot-pgsql test_unreachable
run_case ldap dovecot-ldap test_unreachable
run_case lua dovecot-lua test_lua
run_case gssapi dovecot-gssapi test_gssapi
run_case solr dovecot-solr test_solr

if [ "${#failed[@]}" -gt 0 ]; then
	printf 'FAILED: %s\n' "${failed[@]}"
	exit 1
fi
echo "every module loaded"
