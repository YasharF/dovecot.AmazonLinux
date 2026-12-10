#!/bin/bash
# Install the built RPMs, and what the tests need, on Amazon Linux.
#
#   verify/install.sh /path/to/rpms
#
# Run as root on the RPMs' Amazon Linux release. Makes the vmail user and the
# test accounts test@, sieve@ and fts@example.com, each with password
# testpass, in /etc/dovecot/test-users.

set -eux -o pipefail

RPMS=${1:?usage: install.sh <directory of RPMs>}

# dovecot-flatcurve needs Xapian, which is in SPAL.
dnf -y install spal-release
# procps-ng and findutils let the workflow inspect processes and the mail store
# when a step stalls. python3 runs the test clients inside the container, and
# sqlite makes the database for the SQLite passdb test.
dnf -y install openssl shadow-utils procps-ng findutils python3 sqlite
# WORKAROUND(post-restorecon): dovecot's %post fails without restorecon, and
# AL2027's dnf then cancels the install.
dnf -y install policycoreutils
# END WORKAROUND(post-restorecon)
# Install everything, debuginfo too, so a crash gives a useful backtrace.
dnf -y install "$RPMS"/*.rpm

getent passwd vmail >/dev/null || useradd -u 5000 -d /var/vmail -s /sbin/nologin -M vmail
install -d -o vmail -g vmail -m 0700 /var/vmail

hash=$(doveadm pw -s SHA512-CRYPT -p testpass)
for u in test sieve fts; do
	printf '%s@example.com:%s::::::\n' "$u" "$hash"
done >/etc/dovecot/test-users
chmod 0640 /etc/dovecot/test-users
chgrp dovecot /etc/dovecot/test-users
