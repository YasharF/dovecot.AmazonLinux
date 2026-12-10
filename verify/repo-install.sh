#!/bin/bash
# Install Dovecot from a dnf repository as a user would, and check that the
# installed packages are the ones the repository offers, signed with its key.
#
#   verify/repo-install.sh <distro> <series> [expected-version-release]
#
# Pass the expected version when checking a new upload. Without it, stale
# metadata passes too.
#
# The caller puts /etc/yum.repos.d/dovecot-<distro>-<series>.repo in place,
# pointing at a local copy or at the live site. Run as root on the repository's
# Amazon Linux release.

set -eux -o pipefail

usage='usage: repo-install.sh <distro> <series> [expected-version-release]'
DISTRO=${1:?$usage}
SERIES=${2:?$usage}
EXPECTED=${3:-}
ID=dovecot-$DISTRO-$SERIES
REPO=/etc/yum.repos.d/$ID.repo
[ -s "$REPO" ] || {
	echo "$REPO is not in place"
	exit 1
}

# dovecot-flatcurve needs Xapian, which is in SPAL.
dnf -y install spal-release
# WORKAROUND(post-restorecon): dovecot's %post fails without restorecon, and
# AL2027's dnf then cancels the install.
dnf -y install policycoreutils
# END WORKAROUND(post-restorecon)

dnf -q repolist
dnf list --showduplicates dovecot

# The newest dovecot this repository offers. Getting anything else means dnf
# preferred Amazon Linux's own package, which priority= should prevent.
want=$(dnf -q repoquery --repo="$ID" --qf '%{version}-%{release}\n' dovecot | sort -V | tail -1)
[ -n "$want" ] || {
	echo "the repository offers no dovecot at all"
	exit 1
}

PKGS="dovecot dovecot-imapd dovecot-lmtpd dovecot-sieve dovecot-flatcurve"
# shellcheck disable=SC2086
dnf -y install $PKGS
got=$(rpm -q --qf '%{version}-%{release}' dovecot)
echo "repository offers $want, dnf installed $got"
[ "$want" = "$got" ]

if [ -n "$EXPECTED" ] && [ "$got" != "$EXPECTED" ]; then
	echo "expected $EXPECTED to be the newest, but the repository served $got"
	exit 1
fi

# A host pointed at one series' repository stays on that series.
case "$got" in
"$SERIES".*) echo "on series $SERIES, as asked for" ;;
*)
	echo "asked for series $SERIES but got $got"
	exit 1
	;;
esac

# dnf checked the signatures on install, with the key from gpgkey=. Check the
# repository's packages again against the published key, in an empty rpmdb.
# Each package must fail before the key is imported and pass after.
keyurl=$(sed -n 's/^gpgkey=//p' "$REPO" | head -1)
curl -fsSLo /tmp/key.asc "$keyurl"
mkdir -p /tmp/db
rpm --dbpath /tmp/db --initdb
for p in $PKGS; do
	nevra=$(rpm -q --qf '%{name}-%{version}-%{release}.%{arch}' "$p")
	url=$(dnf -q repoquery --repo="$ID" --location "$nevra" | tail -1)
	curl -fsSLo "/tmp/$p.rpm" "$url"
	if rpm --dbpath /tmp/db -K "/tmp/$p.rpm" 2>&1 | grep -q 'signatures OK'; then
		echo "$p verified with no key imported"
		exit 1
	fi
done
rpm --dbpath /tmp/db --import /tmp/key.asc
for p in $PKGS; do
	rpm --dbpath /tmp/db -K "/tmp/$p.rpm" | grep -q 'digests signatures OK' || {
		rpm --dbpath /tmp/db -Kv "/tmp/$p.rpm"
		echo "$p is not signed by the key at $keyurl"
		exit 1
	}
done

# The binary must report its package's version. Dovecot may add a suffix, as
# in "2.4.5-2 (hash)".
case "$(dovecot --version)" in
"$(rpm -q --qf '%{version}' dovecot)"[\ -]*) ;;
*)
	echo "dovecot --version says $(dovecot --version), not $(rpm -q --qf '%{version}' dovecot)"
	exit 1
	;;
esac
echo "installed $got from $ID"
