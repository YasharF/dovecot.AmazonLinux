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
# DOVECOT_BUILD_WORK elsewhere on such a host, and keep it as short.
# WORKAROUND(short-build-path), all releases: make check creates Unix sockets
# under the build tree, and a socket path can't exceed 107 characters. AL2027's
# rpm adds a <name>-<version>-build directory level, which pushed
# test-imap-client-hibernate's socket past it from /var/tmp/dovecot-build.
WORK=${DOVECOT_BUILD_WORK:-/var/tmp/dv}
TOP=$WORK
# END WORKAROUND(short-build-path)

# The Amazon Linux release being built for. Each WORKAROUND block below says
# which releases it applies to; WORKAROUNDS.md says when each one can go.
AMZN=$(rpm -E '%{?amzn}')
[ -n "$AMZN" ] || AMZN=$(. /etc/os-release && echo "$VERSION_ID")
case $AMZN in
    2023|2027) ;;
    *) echo "no build settings for Amazon Linux '$AMZN'"; exit 1 ;;
esac
# Extra rpmbuild options, from the WORKAROUND blocks.
DEFS=()

# No curl here: the image ships curl-minimal, and asking for curl conflicts with it.
# shadow-utils for useradd and pam for runuser's PAM configuration, both of
# which the AL2027 image lacks.
dnf -y install rpm-build 'dnf-command(builddep)' spal-release shadow-utils pam \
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

# WORKAROUND(mariadb-devel-stub), all releases: the spec build-requires
# mariadb-devel, which Amazon Linux has no package for. The stub provides the
# name and pulls in mariadb-connector-c-devel, which ships the same headers.
install -o builder "$HERE/mariadb-devel-stub.spec" "$WORK/"
build rpmbuild -bb --define "_topdir $TOP" "$WORK/mariadb-devel-stub.spec"
dnf -y install "$TOP"/RPMS/noarch/mariadb-devel-compat-*.rpm
# END WORKAROUND(mariadb-devel-stub)

curl -fsS --retry 5 --retry-delay 5 --retry-all-errors -o "$WORK/dovecot-$V-$R.src.rpm" "$BASE/dovecot-$V-$R.src.rpm"
curl -fsS --retry 5 --retry-delay 5 --retry-all-errors -o "$WORK/dovecot-sieve-$V-$R.src.rpm" "$BASE/dovecot-sieve-$V-$R.src.rpm"
chown builder "$WORK"/*.src.rpm

build rpm -i --define "_topdir $TOP" "$WORK/dovecot-$V-$R.src.rpm"

# WORKAROUND(al2023-no-libunwind), AL2023: its libunwind cannot unwind here,
# and libunwind.so exports a `backtrace` symbol that shadows glibc's working
# one, so linking it breaks both of dovecot's backtrace paths and make check
# dies in test-backtrace. libunwind is used for crash backtraces only. The one
# edit to the spec.
if [ "$AMZN" = 2023 ]; then
	sed -i -e 's/--with-libunwind /--without-libunwind /' \
		-e '/^BuildRequires: libunwind-devel$/d' \
		-e '/^Requires: libunwind$/d' "$TOP/SPECS/dovecot.spec"
	grep -q -- '--without-libunwind' "$TOP/SPECS/dovecot.spec"
fi
# END WORKAROUND(al2023-no-libunwind)

# WORKAROUND(al2027-autopoint-force), AL2027: the spec's autoreconf runs
# autopoint, and AL2027's gettext will not replace the tarball's older
# build-aux/config.rpath unless forced. autoreconf runs $AUTOPOINT instead.
if [ "$AMZN" = 2027 ]; then
	export AUTOPOINT='autopoint --force'
fi
# END WORKAROUND(al2027-autopoint-force)

# WORKAROUND(al2027-weak-usergroup-deps), AL2027: its rpm turns files owned
# by the dovecot user into a hard requirement on user(dovecot) and
# group(dovecot). The spec creates them with useradd in %pre and ships no
# sysusers.d file, so nothing provides them and the packages can't be
# installed. This makes the requirements weak.
if [ "$AMZN" = 2027 ]; then
	DEFS+=(--define '_use_weak_usergroup_deps 1')
fi
# END WORKAROUND(al2027-weak-usergroup-deps)

# WORKAROUND(al2027-systemd-pc), AL2027: configure finds the systemd unit
# directory through systemd.pc. The spec build-requires systemd-devel, which
# carries it on RHEL, but AL2027 ships systemd.pc in the systemd package.
if [ "$AMZN" = 2027 ]; then
	dnf -y install systemd
fi
# END WORKAROUND(al2027-systemd-pc)

dnf -y builddep "$TOP/SPECS/dovecot.spec"
build rpmbuild -ba --define "_topdir $TOP" "${DEFS[@]}" "$TOP/SPECS/dovecot.spec"

# Sieve build-requires the dovecot-devel just built. Its spec is unmodified.
# Install the whole core set, not just dovecot and dovecot-devel: those two need
# libraries that live in the lua and gssapi subpackages.
mapfile -t core < <(find "$TOP/RPMS" -name '*.rpm' \
	! -name '*-debuginfo-*' ! -name '*-debugsource-*' ! -name 'mariadb-devel-compat-*')
# WORKAROUND(post-restorecon), all releases: the dovecot package's %post ends
# with `[ -x /sbin/restorecon ] && restorecon ...`, which exits 1 where
# restorecon is missing, as in a bare container. AL2027's dnf fails the whole
# transaction on that. restorecon is a no-op without SELinux.
dnf -y install policycoreutils
# END WORKAROUND(post-restorecon)
dnf -y install "${core[@]}"
dnf -y builddep "$WORK/dovecot-sieve-$V-$R.src.rpm"
build rpmbuild --rebuild --define "_topdir $TOP" "${DEFS[@]}" "$WORK/dovecot-sieve-$V-$R.src.rpm"

mkdir -p "$DEST"
find "$TOP/RPMS" -name '*.rpm' ! -name 'mariadb-devel-compat-*' \
	-exec mv -t "$DEST" {} +
ls -1 "$DEST"
