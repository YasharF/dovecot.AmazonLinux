#!/bin/bash
# Install the built RPMs on Amazon Linux and run Dovecot in the foreground.
#
#   verify/run.sh /path/to/rpms
#
# Run as root on the RPMs' Amazon Linux release. Listens on 127.0.0.1 ports
# 143, 993, 24 (LMTP) and 4190 (ManageSieve), with user test@example.com and
# password testpass. Runs until killed.
#
# make check tests Dovecot's own code, but never opens a TLS session, indexes
# in Xapian, delivers over LMTP or runs Sieve. This puts the packages in front
# of real clients to test those, with Amazon Linux's OpenSSL and Xapian.

set -eux -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
RPMS=${1:?usage: run.sh <directory of RPMs>}

# dovecot-flatcurve needs Xapian, which is in SPAL.
dnf -y install spal-release
# procps-ng and findutils let the workflow inspect processes and the mail store
# when a step stalls.
dnf -y install openssl shadow-utils procps-ng findutils
# WORKAROUND(post-restorecon): dovecot's %post fails without restorecon, and
# AL2027's dnf then cancels the install.
dnf -y install policycoreutils
# END WORKAROUND(post-restorecon)
# Install everything, debuginfo too, so a crash gives a useful backtrace.
dnf -y install "$RPMS"/*.rpm

getent passwd vmail >/dev/null || useradd -u 5000 -d /var/vmail -s /sbin/nologin -M vmail
install -d -o vmail -g vmail -m 0700 /var/vmail

# Two self-signed certificates: the default, and one for clients that send the
# server name imap-sni.example.com. EC keys, so dovecot.conf's ECDHE-ECDSA
# ciphers work with TLS 1.2 too.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
	-nodes -days 1 -subj /CN=localhost \
	-keyout /etc/dovecot/test.key -out /etc/dovecot/test.crt
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
	-nodes -days 1 -subj /CN=imap-sni.example.com \
	-keyout /etc/dovecot/test-sni.key -out /etc/dovecot/test-sni.crt

printf 'test@example.com:%s::::::\n' "$(doveadm pw -s SHA512-CRYPT -p testpass)" \
	>/etc/dovecot/test-users
chmod 0640 /etc/dovecot/test-users
chgrp dovecot /etc/dovecot/test-users

# The before-script LMTP runs on every delivery. Compile it here, because the
# LMTP process can't write the compiled script into /etc/dovecot.
install -d -m 0755 /etc/dovecot/sieve
install -m 0644 "$HERE/lmtp-before.sieve" /etc/dovecot/sieve/lmtp-before.sieve

# The packaged conf.d turns on protocols that this config sets up itself.
mv /etc/dovecot/conf.d /etc/dovecot/conf.d.packaged
sed "s/@VERSION@/$(rpm -q --qf '%{version}' dovecot)/" \
	"$HERE/dovecot.conf" >/etc/dovecot/dovecot.conf

# sievec reads the config, so it runs after the config is in place.
sievec /etc/dovecot/sieve/lmtp-before.sieve

doveconf -n
exec dovecot -F
