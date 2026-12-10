# Global after-script, run by LMTP on every delivery after any personal script.
#
# :copy files a copy into LmtpAfter only when vnd.dovecot.environment names
# the recipient, and still delivers to INBOX. A message in LmtpAfter shows
# that the after-script ran and read the environment.
require ["fileinto", "copy", "mailbox", "vnd.dovecot.environment"];

if environment :is "vnd.dovecot.username" "test@example.com" {
  fileinto :copy :create "LmtpAfter";
}
