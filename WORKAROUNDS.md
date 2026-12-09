# Workarounds

Each workaround is marked in the code with `WORKAROUND(<id>)`, and a block ends with `END WORKAROUND(<id>)`. To find every place one lives:

```sh
git grep -n 'WORKAROUND(sq-from-fedora)'
```

| ID | Applies to | What | Remove when |
|---|---|---|---|
| [`sq-from-fedora`](#sq-from-fedora) | AL2027 signing | Signs with `sq` unpacked from Fedora 44's package | AL2027 or its SPAL repository ships `sequoia-sq` |
| [`al2027-repo-gpgcheck-off`](#al2027-repo-gpgcheck-off) | AL2027 consumers | `.repo` files don't ask `dnf` to check the metadata signature | AL2027's `librepo` checks post-quantum signatures |
| [`mariadb-devel-stub`](#mariadb-devel-stub) | All builds | A build-only package provides `mariadb-devel` | Dovecot's spec asks for `mariadb-connector-c-devel`, or Amazon Linux ships `mariadb-devel` |
| [`al2023-no-libunwind`](#al2023-no-libunwind) | AL2023 builds | Builds without libunwind; the one edit to a spec | AL2023 is no longer built |
| [`al2027-autopoint-force`](#al2027-autopoint-force) | AL2027 builds | `AUTOPOINT="autopoint --force"` in the build environment | Dovecot's spec runs `autoreconf -fi`, or its tarball's `config.rpath` is current |
| [`al2027-weak-usergroup-deps`](#al2027-weak-usergroup-deps) | AL2027 builds | `--define "_use_weak_usergroup_deps 1"` | Dovecot's spec ships a `sysusers.d` file |
| [`short-build-path`](#short-build-path) | All builds | Builds in `/var/tmp/dv` with rpm's top directory there too | Dovecot's tests make their Unix sockets under a shorter path |
| [`al2027-systemd-pc`](#al2027-systemd-pc) | AL2027 builds | Installs `systemd` before the build, for `systemd.pc` | Dovecot's spec build-requires `pkgconfig(systemd)` |
| [`post-restorecon`](#post-restorecon) | Builds and tests in containers | Installs `policycoreutils` before installing Dovecot | Dovecot's `%post` no longer fails without `restorecon` |
| [`verify-no-fts-autoindex`](#verify-no-fts-autoindex) | Tests only | The test config turns `fts_autoindex` off | Dovecot fixes the flatcurve lock-order deadlock |
| [`verify-lmtp-without-imaptest`](#verify-lmtp-without-imaptest) | Tests only | LMTP delivery is tested with a small Python client instead of `imaptest`'s profile mode | `imaptest`'s profile mode stops panicking |

## sq-from-fedora

**Why.** AL2027's `rpm` checks post-quantum (OpenPGP v6) signatures, but AL2027 has no package that makes them: its `gpg` can't read v6 keys, and it has no `sq`. So signing uses `sq` from Fedora 44's `sequoia-sq` package, fetched from Fedora's build system, checked against a pinned SHA-256, and unpacked without installing.

**Where.**

| File | What |
|---|---|
| `build/fetch-sq.sh` | The whole file: fetches and unpacks Fedora's `sq` |
| `build/sign.sh` | The marked block in the `sq)` case |
| `build/new-al2027-key.sh` | The marked block, and the `rm -rf "$OUT/.sq"` line |
| `README.md` | The sentence about `sq` under *Signing keys* |

**Remove when** `dnf list sequoia-sq` finds it on AL2027, in the core or SPAL repository, at a version that makes RFC 9580 keys with `--profile rfc9580 --cipher-suite mldsa65-ed25519`.

**Swap it out.**

1. In `build/sign.sh`, replace the marked block with:
   ```sh
   dnf -y install sequoia-sq
   SQ=sq
   ```
   If it's in SPAL, `dnf -y install spal-release` first.
2. In `build/new-al2027-key.sh`, replace the marked block with `SQ=${SQ:-sq}`, and delete the `rm -rf "$OUT/.sq"` line.
3. Delete `build/fetch-sq.sh`.
4. Update the README.
5. Run Publish against a Build run, or wait for the next release, and check the AL2027 packages still verify.

Keep this in the other repository too: [postfix.AmazonLinux](https://github.com/YasharF/postfix.AmazonLinux) has the same files.

## al2027-repo-gpgcheck-off

**Why.** AL2027's `dnf` checks post-quantum signatures on packages, but its `librepo` can't check a post-quantum signature on the repository metadata ([librepo#433](https://github.com/rpm-software-management/librepo/issues/433)). With `repo_gpgcheck=1`, `dnf` would refuse the repository.

**Where.** `policy.json`, `distros.al2027.repo_gpgcheck` is `0`. Publish writes it into each AL2027 `.repo` file. The metadata is signed anyway, so nothing else changes.

**Remove when** AL2027's `librepo` includes the fix for librepo#433: a `.repo` file with `repo_gpgcheck=1` and the AL2027 key installs from the published repository.

**Swap it out.**

1. Set `distros.al2027.repo_gpgcheck` to `1` in `policy.json`.
2. The `.repo` files are rewritten on the next publish for AL2027. Hosts keep the copy they downloaded until they fetch it again, so tell users to re-download it.
3. Update the *Signing* table in the README.

`verify/repo-install.sh` needs no change: it checks the metadata signature itself where `gpg` can read the key, and otherwise relies on `dnf`'s own check during the install.

Keep this in the other repository too.

## mariadb-devel-stub

**Why.** The Dovecot project's core spec has `BuildRequires: mariadb-devel`. No Amazon Linux release has a package by that name; `mariadb-connector-c-devel` ships the same headers. The stub provides the name and pulls that package in, so the spec stays unedited and every other build requirement is still checked, which `rpmbuild --nodeps` would not do.

**Where.** `build/mariadb-devel-stub.spec` (the whole file) and the marked block in `build/build.sh`. The stub is never published.

**Remove when** `dnf builddep` on the core source RPM succeeds without it on every release still built: Dovecot's spec asks for `mariadb-connector-c-devel` or `pkgconfig(libmariadb)`, or Amazon Linux ships a `mariadb-devel`.

**Swap it out.** Delete the marked block and `build/mariadb-devel-stub.spec`. Also remove the `! -name 'mariadb-devel-compat-*'` filters in `build/build.sh`, which keep the stub out of the published packages.

## al2023-no-libunwind

**Why.** AL2023's libunwind can't unwind here, and `libunwind.so` exports a `backtrace` symbol that shadows glibc's working one. Linking it breaks both of Dovecot's backtrace paths, and `make check` dies in `test-backtrace`. libunwind is used only for crash backtraces, in `src/lib/backtrace-string.c`. AL2027's libunwind works, and its builds keep it.

**Where.** The marked block in `build/build.sh`: three `sed` lines on the core spec, the one edit to an upstream spec anywhere in this repository.

**Remove when** AL2023 is no longer built (`distros.al2023.build` is `false` in `policy.json`).

**Swap it out.** Delete the marked block.

## al2027-autopoint-force

**Why.** The core spec runs `autoreconf -vi`, which runs `autopoint`. AL2027's gettext refuses to replace the tarball's older `build-aux/config.rpath` unless forced, and the build stops. `autoreconf` runs whatever `$AUTOPOINT` names in place of `autopoint`, so forcing it from the environment leaves the spec unedited. The Sieve spec already runs `autoreconf -fiv` and needs nothing.

**Where.** The marked block in `build/build.sh`. `build()` passes `AUTOPOINT` through to `rpmbuild`; it defaults to plain `autopoint`, which is what `autoreconf` would run anyway.

**Remove when** a build without it succeeds on AL2027: Dovecot's spec runs `autoreconf -fi`, or a release's tarball carries a `config.rpath` as new as AL2027's gettext.

**Swap it out.** Delete the marked block.

## al2027-weak-usergroup-deps

**Why.** AL2027's `rpm` turns files owned by the `dovecot` user into a hard requirement on `user(dovecot)` and `group(dovecot)`. The spec creates those users with `useradd` in `%pre` and ships no `sysusers.d` file, so nothing provides them and `dnf` refuses to install the packages. `_use_weak_usergroup_deps` makes the requirements weak; the users are still created in `%pre`.

**Where.** The marked block in `build/build.sh`, which adds to `DEFS`, passed to both `rpmbuild` calls.

**Remove when** Dovecot's spec ships a `sysusers.d` file (the packages then provide `user(dovecot)` themselves): after a build without it, `rpm -qp --provides dovecot-*.rpm | grep 'user(dovecot)'` finds it.

**Swap it out.** Delete the marked block.

## short-build-path

**Why.** `make check` creates Unix sockets under the build tree, and a Unix socket path can't be longer than 107 characters. AL2027's `rpm` unpacks into an extra `<name>-<version>-build/` directory level, which made `test-imap-client-hibernate`'s socket path 121 characters from `/var/tmp/dovecot-build/rpmbuild/`, and the test failed with "File name too long". From `/var/tmp/dv` it's about 101, and at most about 107 with a long version number and a seven-digit process ID.

**Where.** The marked lines in `build/build.sh` that set `WORK` and `TOP`. `DOVECOT_BUILD_WORK` overrides `WORK`; keep anything set there as short.

**Remove when** the tests put their sockets under a short path of their own (such as `/tmp`), so the build tree's depth no longer matters: `make check` passes with `DOVECOT_BUILD_WORK=/var/tmp/dovecot-build-tree-with-a-long-name`.

**Swap it out.** Set `WORK` back to a descriptive path and `TOP` back to `$WORK/rpmbuild`.

## al2027-systemd-pc

**Why.** Dovecot's `configure` finds the systemd unit directory through `pkg-config systemd`. The spec build-requires `systemd-devel`, which carries `systemd.pc` on RHEL. AL2027, like Fedora, ships `systemd.pc` in the `systemd` package itself, which a bare AL2027 container doesn't have, so `configure` stops with "Cannot determine where to put systemd files".

**Where.** The marked block in `build/build.sh`. It installs a build dependency; the spec is unedited.

**Remove when** `dnf builddep` on the core source RPM pulls `systemd` in by itself on AL2027: the spec build-requires `pkgconfig(systemd)` or `systemd`.

**Swap it out.** Delete the marked block.

## post-restorecon

**Why.** The `dovecot` package's `%post` ends with `[ -x /sbin/restorecon ] && /sbin/restorecon -R /run/dovecot`. Where `restorecon` isn't installed, as in a bare container, that last line exits 1, so the scriptlet fails. AL2023's `dnf` only warns about a failing `%post`; AL2027's `dnf` fails the whole transaction. Installing `policycoreutils`, which provides `restorecon`, makes the line succeed: `restorecon` does nothing where SELinux is off. Real AL2027 hosts have it already, because SELinux is on by default.

**Where.** The marked blocks in `build/build.sh` (before the core packages are installed to build Sieve against), `verify/run.sh` and `verify/repo-install.sh`. The README's install notes mention it for containers.

**Remove when** Dovecot's `%post` ends with something that succeeds without `restorecon` (such as `|| :`): `rpm -qp --scripts dovecot-*.x86_64.rpm` shows it.

**Swap it out.** Delete the marked blocks and the README note.

## verify-no-fts-autoindex

**Why.** Test config only; it doesn't change the packages. With `fts_autoindex`, `indexer-worker` takes Xapian's lock before the Maildir uidlist lock while everything else takes them the other way round, and `imaptest`'s concurrent run deadlocks about half the time. With it off, indexing happens in the searching process, and searches still go through Xapian because `fts_search_read_fallback` is off too.

**Where.** `verify/dovecot.conf`, at the marker.

**Remove when** Dovecot fixes the lock order in flatcurve: the concurrent `imaptest` step in `verify.yml` passes repeatedly with `fts_autoindex = yes`.

**Swap it out.** Set `fts_autoindex = yes` and delete the comment.

## verify-lmtp-without-imaptest

**Why.** Test harness only; it doesn't change the packages. `imaptest` speaks LMTP only in its profile mode, and the current `dovecot/imaptest` image (the `latest` tag, the only one published) panics there with `Panic: settings_get() - event has no SETTINGS_EVENT_ROOT`, before sending anything. `verify/lmtp-deliver.py` delivers one message over LMTP with Python's `smtplib.LMTP`, and the step checks it reached INBOX and that the Sieve before-script filed its copy. What it no longer covers is an IDLEing IMAP client noticing the delivery.

**Where.** The marked step in `.github/workflows/verify.yml`, and `verify/lmtp-deliver.py`. `verify/imaptest-profile.conf` is kept for when profile mode works again.

**Remove when** this runs without a panic against a Dovecot started by `verify/run.sh`:

```sh
docker run --rm --network host -v "$PWD/dovecot-crlf:/mbox:ro" \
  -v "$PWD/verify/imaptest-profile.conf:/profile.conf:ro" dovecot/imaptest \
  host=127.0.0.1 port=993 ssl=any-cert user=test@example.com pass=testpass \
  mbox=/mbox profile=/profile.conf secs=30 error_quit disconnect_quit
```

**Swap it out.** Replace the marked step with one that runs the command above and then the same `LmtpSieved` search, and delete `verify/lmtp-deliver.py`.
