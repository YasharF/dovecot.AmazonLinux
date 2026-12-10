#!/bin/bash
# Flatcurve with fts_autoindex on: LMTP delivery is indexed without any
# search, and the language filters and tokenizers decide what a search finds.
#
#   verify/flatcurve.sh
#
# Run as root after verify/install.sh, in a container of its own. There's one
# LMTP client and no IMAP client, and each search waits until indexing is
# done, so indexer-worker never runs beside another process. Together they
# can deadlock (see the verify-no-fts-autoindex workaround in dovecot.conf).

set -eux -o pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=$(rpm -q --qf '%{version}' dovecot)
CONF=/etc/dovecot/verify-flatcurve.conf
LOG=/var/log/dovecot-flatcurve.log
ACCOUNT=fts@example.com

on_exit() {
	[ $? = 0 ] || cat "$LOG"
	doveadm -c "$CONF" stop || true
}
trap on_exit EXIT

cat >"$CONF" <<EOF
dovecot_config_version = $VERSION
dovecot_storage_version = $VERSION
base_dir = /run/dovecot-flatcurve
log_path = $LOG
listen = 127.0.0.1
ssl = no
protocols {
  lmtp = yes
}
postmaster_address = postmaster@example.com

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

service lmtp {
  inet_listener lmtp {
    port = 24
  }
}

mail_plugins {
  fts = yes
  fts_flatcurve = yes
}
fts flatcurve {
}
fts_autoindex = yes
# A failed index lookup must fail the search, not fall back to reading every
# message.
fts_search_read_fallback = no

language en {
  language_default = yes
  language_filters {
    normalizer-icu = yes
    snowball = yes
    stopwords = yes
  }
  language_tokenizers {
    generic = yes
    email-address = yes
  }
}
EOF
doveconf -c "$CONF" -n

dovecot -c "$CONF"
for i in $(seq 1 30); do
	(exec 3<>/dev/tcp/127.0.0.1/24) 2>/dev/null && break
	[ "$i" = 30 ] && {
		echo "dovecot never listened on 24"
		exit 1
	}
	sleep 1
done

deliver() { # marker body
	python3 "$HERE/lmtp-deliver.py" --to "$ACCOUNT" --marker "$1" --body "$2"
}
deliver fts-icu "Meet me at the Café Zürich at noon."
deliver fts-stem "She was running late for the train."
deliver fts-address "Please write to bob@example.org about it."
deliver fts-words "Bob called from the example org office."

indexed() {
	doveadm -c "$CONF" fts flatcurve stats -u "$ACCOUNT" INBOX
}

# fts_autoindex: indexer-worker indexes each delivery. Nothing has searched
# yet, so only indexer-worker can have put the messages in the index.
for i in $(seq 1 60); do
	stats=$(indexed 2>&1) || true
	grep -q 'messages=4' <<<"$stats" && break
	[ "$i" = 60 ] && {
		echo "after 60s, the index doesn't hold the 4 delivered messages: $stats"
		exit 1
	}
	sleep 1
done
echo "indexed at delivery: $stats"

expect_hits() { # count term why
	local got
	got=$(doveadm -c "$CONF" search -u "$ACCOUNT" mailbox INBOX body "$2" | wc -l)
	echo "SEARCH BODY $2: $got (expected $1)"
	[ "$got" = "$1" ] || {
		echo "$3"
		exit 1
	}
}

searches() {
	expect_hits 1 cafe "normalizer-icu should match Café without its accent"
	expect_hits 1 runs "snowball should stem runs and running to the same word"
	expect_hits 1 bob@example.org "the email-address tokenizer should keep the address as one term"
	expect_hits 0 flatcurveabsentterm "a term in no message matched"
}
searches

# The index is on disk, so new processes reuse it, and survives the
# maintenance commands.
doveadm -c "$CONF" fts rescan -u "$ACCOUNT"
searches
doveadm -c "$CONF" fts optimize -u "$ACCOUNT"
searches
stats=$(indexed)
echo "after rescan and optimize: $stats"
grep -q 'messages=4' <<<"$stats" || {
	echo "the index no longer holds the 4 messages"
	exit 1
}
echo "Flatcurve works"
