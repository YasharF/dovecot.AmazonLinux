-- Lua passdb for verify/modules.sh. Knows one user, lua@example.com, with
-- password luapass.
function auth_passdb_lookup(req)
  if req.user == "lua@example.com" then
    return dovecot.auth.PASSDB_RESULT_OK, "password={PLAIN}luapass"
  end
  return dovecot.auth.PASSDB_RESULT_USER_UNKNOWN, "no such user"
end
