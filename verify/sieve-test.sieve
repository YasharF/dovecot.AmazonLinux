# Run by sieve-test, Pigeonhole's own script tester. Files a matching message
# into a mailbox other than INBOX, so a message left in INBOX shows that
# fileinto didn't run.
require ["fileinto", "mailbox"];

if header :contains "subject" "SIEVE-VERIFY" {
  fileinto :create "Sieved";
}
