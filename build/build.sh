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
# Build outside $PWD. In CI, $PWD is a bind mount of the runner's workspace,
# where test-cpu-limit's CPU-time tests have hung for hours. An AL2027 host
# mounts /var/tmp noexec, so set DOVECOT_BUILD_WORK to another short directory
# there.
# WORKAROUND(short-build-path): make check creates Unix sockets in the build
# tree, and a socket path can't be longer than 107 characters. AL2027's rpm
# adds a <name>-<version>-build directory level, so the tree's path must be
# short.
WORK=${DOVECOT_BUILD_WORK:-/var/tmp/dv}
TOP=$WORK
# END WORKAROUND(short-build-path)

# The Amazon Linux release being built for.
AMZN=$(rpm -E '%{?amzn}')
[ -n "$AMZN" ] || AMZN=$(. /etc/os-release && echo "$VERSION_ID")
case $AMZN in
2023 | 2027) ;;
*)
	echo "no build settings for Amazon Linux '$AMZN'"
	exit 1
	;;
esac
# Extra rpmbuild options from the WORKAROUND blocks.
DEFS=()

# curl isn't listed: the image has curl-minimal, which conflicts with it.
# The AL2027 image lacks shadow-utils, for useradd, and pam, for runuser.
dnf -y install rpm-build 'dnf-command(builddep)' spal-release shadow-utils pam \
	findutils tar gzip gcc gcc-c++ make patch util-linux

# dnf needs root, and rpmbuild must not run as root. Some tests make a file
# unreadable and expect reading it to fail, but root can still read it.
id builder >/dev/null 2>&1 || useradd -m builder
build() { runuser -u builder -- env "AUTOPOINT=${AUTOPOINT:-autopoint}" "$@"; }

# The build tree is deleted with the container, so copy each test-suite.log
# to $PWD first. Only test-suite.log names a failing test. The Build workflow
# prints them.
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

# WORKAROUND(mariadb-devel-stub): the spec needs mariadb-devel to build, and
# Amazon Linux has no such package. The stub provides the name and pulls in
# mariadb-connector-c-devel, which has the same headers.
install -o builder "$HERE/mariadb-devel-stub.spec" "$WORK/"
build rpmbuild -bb --define "_topdir $TOP" "$WORK/mariadb-devel-stub.spec"
dnf -y install "$TOP"/RPMS/noarch/mariadb-devel-compat-*.rpm
# END WORKAROUND(mariadb-devel-stub)

curl -fsS --retry 5 --retry-delay 5 --retry-all-errors -o "$WORK/dovecot-$V-$R.src.rpm" "$BASE/dovecot-$V-$R.src.rpm"
curl -fsS --retry 5 --retry-delay 5 --retry-all-errors -o "$WORK/dovecot-sieve-$V-$R.src.rpm" "$BASE/dovecot-sieve-$V-$R.src.rpm"
chown builder "$WORK"/*.src.rpm

build rpm -i --define "_topdir $TOP" "$WORK/dovecot-$V-$R.src.rpm"

# WORKAROUND(al2023-no-libunwind): AL2023's libunwind can't unwind these
# binaries, and its backtrace symbol hides glibc's. Linking it breaks Dovecot's
# crash backtraces and make check. This is the only edit to the spec.
if [ "$AMZN" = 2023 ]; then
	sed -i -e 's/--with-libunwind /--without-libunwind /' \
		-e '/^BuildRequires: libunwind-devel$/d' \
		-e '/^Requires: libunwind$/d' "$TOP/SPECS/dovecot.spec"
	grep -q -- '--without-libunwind' "$TOP/SPECS/dovecot.spec"
fi
# END WORKAROUND(al2023-no-libunwind)

# WORKAROUND(al2027-autopoint-force): AL2027's gettext won't replace the
# tarball's older build-aux/config.rpath unless forced. autoreconf runs
# $AUTOPOINT in place of autopoint.
if [ "$AMZN" = 2027 ]; then
	export AUTOPOINT='autopoint --force'
fi
# END WORKAROUND(al2027-autopoint-force)

# WORKAROUND(al2027-weak-usergroup-deps): AL2027's rpm makes files owned by
# the dovecot user require user(dovecot) and group(dovecot). No package
# provides them, because the spec creates the user in %pre. Weak requirements
# let the packages install.
if [ "$AMZN" = 2027 ]; then
	DEFS+=(--define '_use_weak_usergroup_deps 1')
fi
# END WORKAROUND(al2027-weak-usergroup-deps)

# WORKAROUND(al2027-systemd-pc): configure needs systemd.pc. The spec asks for
# systemd-devel, but AL2027 ships systemd.pc in the systemd package.
if [ "$AMZN" = 2027 ]; then
	dnf -y install systemd
fi
# END WORKAROUND(al2027-systemd-pc)

dnf -y builddep "$TOP/SPECS/dovecot.spec"
build rpmbuild -ba --define "_topdir $TOP" "${DEFS[@]}" "$TOP/SPECS/dovecot.spec"

# Sieve needs the dovecot-devel just built. Install every core package,
# because dovecot and dovecot-devel need libraries from the lua and gssapi
# subpackages.
mapfile -t core < <(find "$TOP/RPMS" -name '*.rpm' \
	! -name '*-debuginfo-*' ! -name '*-debugsource-*' ! -name 'mariadb-devel-compat-*')
# WORKAROUND(post-restorecon): the dovecot package's %post fails without
# restorecon, and AL2027's dnf then cancels the whole install. restorecon does
# nothing without SELinux.
dnf -y install policycoreutils
# END WORKAROUND(post-restorecon)
dnf -y install "${core[@]}"
dnf -y builddep "$WORK/dovecot-sieve-$V-$R.src.rpm"
build rpmbuild --rebuild --define "_topdir $TOP" "${DEFS[@]}" "$WORK/dovecot-sieve-$V-$R.src.rpm"

mkdir -p "$DEST"
find "$TOP/RPMS" -name '*.rpm' ! -name 'mariadb-devel-compat-*' \
	-exec mv -t "$DEST" {} +
ls -1 "$DEST"
