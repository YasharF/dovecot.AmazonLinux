# Global before-script, run by LMTP on every delivery.
#
# :copy files a copy into LmtpSieved and still delivers to INBOX. A message in
# LmtpSieved shows that Sieve ran during delivery, not only under sieve-test.
require ["fileinto", "copy", "mailbox"];

fileinto :copy :create "LmtpSieved";
