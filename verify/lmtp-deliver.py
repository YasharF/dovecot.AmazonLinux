"""Deliver one message to Dovecot over LMTP and report whether it was accepted.

    lmtp-deliver.py --to test@example.com --marker lmtp-verify [--body TEXT]
    lmtp-deliver.py --socket /var/spool/mta/lmtp --to ... --marker ...

Exits non-zero if the connection or the delivery is refused. The subject
carries the marker the workflow searches for.
"""
import argparse
import smtplib
import sys
from email.message import EmailMessage

ap = argparse.ArgumentParser()
ap.add_argument("--host", default="127.0.0.1")
ap.add_argument("--port", type=int, default=24)
ap.add_argument("--socket", help="a Unix socket to connect to, in place of --host and --port")
ap.add_argument("--sender", default="verify@example.com")
ap.add_argument("--to", required=True)
ap.add_argument("--marker", required=True)
ap.add_argument("--body", default="delivered over LMTP by verify/lmtp-deliver.py")
a = ap.parse_args()

msg = EmailMessage()
msg["From"] = a.sender
msg["To"] = a.to
msg["Subject"] = a.marker
msg.set_content(a.body + "\n")

# smtplib.LMTP takes a host starting with / as a Unix socket.
with smtplib.LMTP(a.socket or a.host, a.port, timeout=30) as s:
    refused = s.send_message(msg)
if refused:
    print("refused:", refused, file=sys.stderr)
    sys.exit(1)
print("delivered:", a.marker)
