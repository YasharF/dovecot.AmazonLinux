#!/bin/bash
# Rebuild the Dovecot project's core and Sieve source RPMs for Amazon Linux.
#
#   build/build.sh 2.4.5 2 https://repo.dovecot.org/ce-2.4-latest/rhel/10/SRPMS
#
# Run as root on the Amazon Linux release to build for (a container is fine).
# RPMs land in ./out/RPMS.

set -eux -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
usage='usage: build.sh <dovecot-version> <upstream-srpm-release> <SRPMS url>'
V=${1:?$usage}
R=${2:?$usage}
BASE=${3:?$usage}
DEST=$PWD/out/RPMS
LOGS=$PWD/out/test-logs
# Not $PWD: in CI that's a bind mount of the runner's workspace, and
# src/lib/test-cpu-limit's system-CPU-time subtests have hung for hours over
# one. An AL2027 host (not a container) mounts /var/tmp noexec; set
# DOVECOT_BUILD_WORK elsewhere on such a host.
WORK=${DOVECOT_BUILD_WORK:-/var/tmp/dovecot-build}
TOP=$WORK/rpmbuild

# Per release. Each change is explained where it is applied below.
AMZN=$(rpm -E '%{?amzn}')
[ -n "$AMZN" ] || AMZN=$(. /etc/os-release && echo "$VERSION_ID")
DEFS=()
case $AMZN in
    2023) WITHOUT_LIBUNWIND=1 ;;
    2027)
        WITHOUT_LIBUNWIND=0
        export AUTOPOINT='autopoint --force'
        DEFS+=(--define '_use_weak_usergroup_deps 1')
        ;;
    *) echo "no build settings for Amazon Linux '$AMZN'"; exit 1 ;;
esac

# No curl here: the image ships curl-minimal, and asking for curl conflicts with it.
dnf -y install rpm-build 'dnf-command(builddep)' spal-release \
	findutils tar gzip gcc gcc-c++ make patch util-linux

# dnf needs root, rpmbuild must not have it: make check has tests that chmod a
# file to 000 and expect reading it to fail, which it does not for root.
id builder >/dev/null 2>&1 || useradd -m builder
build() { runuser -u builder -- env "AUTOPOINT=${AUTOPOINT:-autopoint}" "$@"; }

# The work tree is inside the container, which docker removes on exit, so
# test-suite.log -- the only place automake names a failing subtest -- has to be
# copied back to $PWD first. The Build workflow prints these.
save_test_logs() {
	[ -d "$TOP/BUILD" ] || return 0
	rm -rf "$LOGS"
	mkdir -p "$LOGS"
	(cd "$TOP/BUILD" && find . -name test-suite.log \
		-exec cp --parents {} "$LOGS/" \;) || true
}
trap save_test_logs EXIT

rm -rf "$WORK"
mkdir -p "$WORK"
chown builder "$WORK"

# Amazon Linux has no package named mariadb-devel. mariadb-connector-c-devel
# ships the same headers, so the stub provides the name and the spec's
# BuildRequires stays as it is.
install -o builder "$HERE/mariadb-devel-stub.spec" "$WORK/"
build rpmbuild -bb --define "_topdir $TOP" "$WORK/mariadb-devel-stub.spec"
dnf -y install "$TOP"/RPMS/noarch/mariadb-devel-compat-*.rpm

curl -fsS --retry 5 --retry-delay 5 --retry-all-errors -o "$WORK/dovecot-$V-$R.src.rpm" "$BASE/dovecot-$V-$R.src.rpm"
curl -fsS --retry 5 --retry-delay 5 --retry-all-errors -o "$WORK/dovecot-sieve-$V-$R.src.rpm" "$BASE/dovecot-sieve-$V-$R.src.rpm"
chown builder "$WORK"/*.src.rpm

build rpm -i --define "_topdir $TOP" "$WORK/dovecot-$V-$R.src.rpm"

# AL2023 only. Its libunwind cannot unwind here, and libunwind.so exports a
# `backtrace` symbol that shadows glibc's working one, so linking it breaks
# both of dovecot's backtrace paths and make check dies in test-backtrace.
# libunwind is used by src/lib/backtrace-string.c and nothing else, for crash
# backtraces only. Without it, make check passes. AL2027's libunwind works.
if [ "$WITHOUT_LIBUNWIND" = 1 ]; then
	sed -i -e 's/--with-libunwind /--without-libunwind /' \
		-e '/^BuildRequires: libunwind-devel$/d' \
		-e '/^Requires: libunwind$/d' "$TOP/SPECS/dovecot.spec"
	grep -q -- '--without-libunwind' "$TOP/SPECS/dovecot.spec"
fi

# AL2027 only, in DEFS and AUTOPOINT above:
# - The spec's autoreconf runs autopoint, and AL2027's gettext will not replace
#   the tarball's older build-aux/config.rpath unless forced. autoreconf runs
#   $AUTOPOINT in its place, so the spec stays as it is.
# - AL2027's rpm turns files owned by the dovecot user into a hard requirement
#   on user(dovecot) and group(dovecot). The spec creates them with useradd in
#   %pre and ships no sysusers.d file, so nothing provides them and the
#   packages can't be installed. _use_weak_usergroup_deps makes them weak.

dnf -y builddep "$TOP/SPECS/dovecot.spec"
build rpmbuild -ba --define "_topdir $TOP" "${DEFS[@]}" "$TOP/SPECS/dovecot.spec"

# Sieve build-requires the dovecot-devel just built. Its spec is unmodified.
# Install the whole core set, not just dovecot and dovecot-devel: those two need
# libraries that live in the lua and gssapi subpackages.
mapfile -t core < <(find "$TOP/RPMS" -name '*.rpm' \
	! -name '*-debuginfo-*' ! -name '*-debugsource-*' ! -name 'mariadb-devel-compat-*')
dnf -y install "${core[@]}"
dnf -y builddep "$WORK/dovecot-sieve-$V-$R.src.rpm"
build rpmbuild --rebuild --define "_topdir $TOP" "${DEFS[@]}" "$WORK/dovecot-sieve-$V-$R.src.rpm"

mkdir -p "$DEST"
find "$TOP/RPMS" -name '*.rpm' ! -name 'mariadb-devel-compat-*' \
	-exec mv -t "$DEST" {} +
ls -1 "$DEST"
