"""Authenticate through a Dovecot auth socket, as an MTA does for SASL.

    auth-client.py --socket /var/spool/mta/auth --user test@example.com \
        --password testpass [--secured] --expect ok

Speaks Dovecot's auth client protocol: the server lists its mechanisms, and
the client sends one PLAIN request. --secured says the MTA's own client used
TLS, as Postfix does. Exits 0 when the result is the expected one.
"""
import argparse
import base64
import os
import socket
import sys

ap = argparse.ArgumentParser()
ap.add_argument("--socket", required=True)
ap.add_argument("--user", required=True)
ap.add_argument("--password", required=True)
ap.add_argument("--secured", action="store_true")
ap.add_argument("--expect", choices=["ok", "fail"], required=True)
a = ap.parse_args()

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(30)
s.connect(a.socket)
f = s.makefile("rwb")


def send(line):
    f.write(line.encode() + b"\n")
    f.flush()


def recv():
    line = f.readline()
    if not line:
        sys.exit("the server closed the connection")
    return line.decode().rstrip("\n")


send("VERSION\t1\t2")
send("CPID\t%d" % os.getpid())
mechs = []
while True:
    fields = recv().split("\t")
    if fields[0] == "MECH":
        mechs.append(fields[1])
    elif fields[0] == "DONE":
        break
print("mechanisms:", " ".join(mechs))
if "PLAIN" not in mechs:
    sys.exit("the server does not offer PLAIN")

resp = base64.b64encode(b"\0" + a.user.encode() + b"\0" + a.password.encode()).decode()
req = ["AUTH", "1", "PLAIN", "service=smtp", "nologin"]
if a.secured:
    req.append("secured")
req.append("resp=" + resp)
send("\t".join(req))

reply = recv()
print("reply:", reply)
if reply.startswith("OK\t1"):
    result = "ok"
elif reply.startswith("FAIL\t1"):
    result = "fail"
else:
    sys.exit("unexpected reply")
if result != a.expect:
    sys.exit("expected %s, got %s" % (a.expect, result))
print("result:", result, "as expected")
