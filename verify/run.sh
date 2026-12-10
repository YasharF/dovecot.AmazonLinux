#!/bin/bash
# Install the built RPMs on Amazon Linux and run Dovecot in the foreground.
#
#   verify/run.sh /path/to/rpms
#
# Run as root on the RPMs' Amazon Linux release. Listens on 127.0.0.1 ports
# 143, 993, 995 (POP3S), 587 (submission), 24 (LMTP) and 4190 (ManageSieve),
# and on two Unix sockets for an MTA in /var/spool/mta. The accounts are in
# verify/install.sh. Submission relays to 127.0.0.1:2525. Runs until killed.
#
# make check tests Dovecot's own code, but never opens a TLS session, indexes
# in Xapian, delivers over LMTP or runs Sieve. This puts the packages in front
# of real clients to test those, with Amazon Linux's OpenSSL and Xapian.

set -eux -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
RPMS=${1:?usage: run.sh <directory of RPMs>}

"$HERE/install.sh" "$RPMS"

# The user an MTA such as Postfix runs as. It owns the LMTP and auth sockets.
getent passwd mta >/dev/null || useradd -r -M -d /var/spool/mta -s /sbin/nologin mta
install -d -m 0755 /var/spool/mta

# Two self-signed certificates: the default, and one for clients that send the
# server name imap-sni.example.com. EC keys, so dovecot.conf's ECDHE-ECDSA
# ciphers work with TLS 1.2 too.
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
	-nodes -days 1 -subj /CN=localhost \
	-keyout /etc/dovecot/test.key -out /etc/dovecot/test.crt
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 \
	-nodes -days 1 -subj /CN=imap-sni.example.com \
	-keyout /etc/dovecot/test-sni.key -out /etc/dovecot/test-sni.crt

# The before- and after-scripts LMTP runs on every delivery. Compile them here,
# because the LMTP process can't write the compiled scripts into /etc/dovecot.
install -d -m 0755 /etc/dovecot/sieve
install -m 0644 "$HERE/lmtp-before.sieve" "$HERE/lmtp-after.sieve" /etc/dovecot/sieve/

# The packaged conf.d turns on protocols that this config sets up itself.
mv /etc/dovecot/conf.d /etc/dovecot/conf.d.packaged
sed "s/@VERSION@/$(rpm -q --qf '%{version}' dovecot)/" \
	"$HERE/dovecot.conf" >/etc/dovecot/dovecot.conf

# sievec reads the config, so it runs after the config is in place.
sievec /etc/dovecot/sieve/lmtp-before.sieve
sievec /etc/dovecot/sieve/lmtp-after.sieve

doveconf -n
exec dovecot -F
