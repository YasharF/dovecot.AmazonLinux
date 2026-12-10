# A per-user script, uploaded and activated for sieve@example.com by the
# workflow. Files every message into Personal.
require ["fileinto", "mailbox"];

fileinto :create "Personal";
