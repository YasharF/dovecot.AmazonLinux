# Dovecot for Amazon Linux

Current Dovecot Community Edition releases as signed RPMs for Amazon Linux 2023 and Amazon Linux 2027, for `x86_64` and `aarch64`, published as `dnf` repositories.

AL2023 ships Dovecot 2.3, which is end of life. The AL2027 preview ships Dovecot 2.4, but built without full-text search through Xapian (flatcurve), the snowball stemmer and Lua. The Dovecot project publishes RPMs for RHEL but not for Amazon Linux. This project rebuilds the project's RHEL source RPMs on each Amazon Linux release, with everything turned on, usually within a day of release.

## Install

Uninstall Amazon Linux's `dovecot-pigeonhole` first if you have it: this repository's `dovecot-sieve` conflicts with it, and `dnf` refuses the transaction otherwise. Dovecot 2.4 won't read a 2.3 config; see the [2.3 to 2.4 upgrade guide](https://doc.dovecot.org/latest/installation/upgrade/2.3-to-2.4.html).

`dovecot-flatcurve` needs Xapian, which Amazon Linux ships only through its SPAL repository. Skip `spal-release` if you don't need `dovecot-flatcurve`.

```sh
# Amazon Linux 2027, Dovecot 2.4
dnf install spal-release
curl -fsSLo /etc/yum.repos.d/dovecot-al2027-2.4.repo https://yasharf.github.io/dovecot.AmazonLinux/dovecot-al2027-2.4.repo
dnf install dovecot dovecot-imapd dovecot-lmtpd dovecot-sieve dovecot-flatcurve
```

```sh
# Amazon Linux 2023, Dovecot 2.4
dnf install spal-release
curl -fsSLo /etc/yum.repos.d/dovecot-al2023-2.4.repo https://yasharf.github.io/dovecot.AmazonLinux/dovecot-al2023-2.4.repo
dnf install dovecot dovecot-imapd dovecot-lmtpd dovecot-sieve dovecot-flatcurve
```

The repository sets `priority=5`, because Amazon Linux's own repository is priority 10 and `dnf` compares priority before version.

In a container, install `policycoreutils` first. The `dovecot` package's install script fails where `restorecon` is missing, and AL2027's `dnf` then refuses the whole install ([`post-restorecon`](WORKAROUNDS.md#post-restorecon)). Hosts have it already.

The first `dnf` command asks you to accept the signing key.

## Signing

| Release | Key | Packages checked (`gpgcheck`) | Repository metadata checked (`repo_gpgcheck`) |
|---|---|---|---|
| AL2023 | [`RPM-GPG-KEY-yasharf-al2023`](https://yasharf.github.io/dovecot.AmazonLinux/RPM-GPG-KEY-yasharf-al2023), RSA-4096, fingerprint `777625EB8DD729DED69AFAE51AC59EAA21B89A3C` | yes | yes |
| AL2027 | [`RPM-GPG-KEY-yasharf-al2027`](https://yasharf.github.io/dovecot.AmazonLinux/RPM-GPG-KEY-yasharf-al2027), post-quantum ML-DSA-65+Ed25519 (OpenPGP v6) | yes | not yet |

AL2027's `rpm` and `dnf` check post-quantum package signatures. Its `dnf` can't yet check a post-quantum signature on the repository metadata ([librepo#433](https://github.com/rpm-software-management/librepo/issues/433)), so the AL2027 `.repo` files set `repo_gpgcheck=0` for now. The metadata is signed anyway, so turning the check on later needs no change here beyond the `.repo` files (workaround [`al2027-repo-gpgcheck-off`](WORKAROUNDS.md#al2027-repo-gpgcheck-off)).

AL2023's `rpm` can't check anything newer than RSA, so AL2023 keeps an RSA key. The same keys sign [Postfix for Amazon Linux](https://github.com/YasharF/postfix.AmazonLinux).

## Choosing a version

There's one repository per Dovecot release series (2.4, 2.5, ...). The 2.4 repository serves every 2.4 release, so `dnf upgrade` takes you from 2.4.5 to 2.4.6, and never to 2.5. Moving to a new series is something you do deliberately, by swapping the `.repo` file, after reading the release notes and the upgrade guide.

Published builds stay available: `dnf list --showduplicates dovecot` lists them, and `dnf install dovecot-2:2.4.5-2` installs one.

## SELinux

Every Dovecot 2.4 process maps its configuration file into memory.

| Release | What to do |
|---|---|
| AL2027 | Nothing. Its SELinux policy already allows it. |
| AL2023 | Its policy predates Dovecot 2.4 and has no rule for it. In permissive mode, AL2023's default, Dovecot works and SELinux logs a denial each time a Dovecot process starts. In enforcing mode, Dovecot won't start. Add the three rules Fedora added in [Fedora bug 2370124](https://bugzilla.redhat.com/show_bug.cgi?id=2370124), below. |

Create `dovecot_al2023.cil` containing:

```
(allow dovecot_t      dovecot_var_run_t (file (map)))
(allow dovecot_auth_t dovecot_var_run_t (file (map)))
(allow dovecot_t      dovecot_tmp_t     (file (map)))
```

Then install it as a local SELinux module with `sudo semodule -i dovecot_al2023.cil`. It stays installed across reboots; `sudo semodule -r dovecot_al2023` removes it.

## Build policy

| What | Policy |
|---|---|
| Amazon Linux releases | The newest release, once Amazon releases it. The release before it keeps being built for at least a year after that. |
| Dovecot series | The newest two series, unless a series reaches end of life first. |
| Builds per series | Only the newest release of each series. Older releases are not rebuilt. |
| End of life | A series leaves the policy when the Dovecot project stops maintaining it, whatever any distribution does. |
| Removal | Nothing is removed automatically. An operator may remove a series that's no longer built. |

When a new Dovecot series comes out, move to it within months: the oldest series then leaves the policy.

## How it works

Four GitHub Actions workflows run in a chain:

| Workflow | Does |
|---|---|
| `watch.yml` | Daily. Works out what `policy.json` calls for that isn't published yet, and reports when Amazon Linux's release dates call for a policy change. New series are found by trying the next minor and major `ce-<series>-latest` directory on repo.dovecot.org. |
| `build.yml` | Rebuilds the core and Sieve source RPMs in a container of each Amazon Linux release, for both architectures, with the full `make check`. |
| `verify.yml` | Installs the RPMs in a clean container, starts Dovecot, and runs `imaptest` over TLS, searches through Xapian, LMTP delivery with a Sieve script, ManageSieve, and SNI certificate selection. |
| `publish.yml` | Signs the RPMs and the metadata, installs from the assembled repository before uploading, uploads, and installs again from the live site. If that fails, the distribution's upload is reverted and the next `watch.yml` run rebuilds it. |

Dependabot proposes updates to the actions the workflows use. The container images and runner labels are in `policy.json`.

A failure for one Amazon Linux release, Dovecot series or architecture doesn't stop the others. A release is published only when it verified on every architecture it was built for.

### policy.json

Edited by hand. Watch reads it every day.

| Field | Meaning |
|---|---|
| `series_count` | How many of the newest Dovecot series to build |
| `oldest_series` | Never build a series older than this |
| `exclude_series` | Series not to build, such as one that reached end of life |
| `distros.<name>.build` | `false` stops building for that Amazon Linux release; what's published stays |
| `distros.<name>.image` | Container image to build and test in |
| `distros.<name>.srpms` | Which of the Dovecot project's RHEL source RPMs to rebuild |
| `distros.<name>.eol_cycle` | The release's name at [endoflife.date](https://endoflife.date/amazon-linux), for the release dates Watch reports |
| `distros.<name>.signer` | `gpg` (classic key) or `sq` (post-quantum key) |
| `distros.<name>.repo_gpgcheck` | Whether the `.repo` files ask `dnf` to check the metadata signature |
| `runners` | The GitHub runner for each architecture |

### Changes to the upstream specs

The Dovecot sources are not touched, and the Sieve spec is used unedited. Every change is a workaround; [WORKAROUNDS.md](WORKAROUNDS.md) says where each is marked in the code, and when and how to remove it.

| Release | Source RPMs | Change | Why | Workaround |
|---|---|---|---|---|
| both | | [`build/mariadb-devel-stub.spec`](build/mariadb-devel-stub.spec), a build-only package | The core spec has `BuildRequires: mariadb-devel`, which Amazon Linux has no package for. The stub provides the name and pulls in `mariadb-connector-c-devel`, which ships the same headers, so the spec stays unedited. | [`mariadb-devel-stub`](WORKAROUNDS.md#mariadb-devel-stub) |
| AL2023 | RHEL 9 | Three `sed` lines turn off libunwind in the core spec | AL2023's libunwind can't unwind here, and it exports a `backtrace` symbol that shadows glibc's, which breaks both of Dovecot's backtrace paths and `make check`. libunwind is used for crash backtraces only. | [`al2023-no-libunwind`](WORKAROUNDS.md#al2023-no-libunwind) |
| AL2027 | RHEL 10 | None to the specs. `AUTOPOINT="autopoint --force"` in the build environment | AL2027's gettext won't replace the tarball's older `build-aux/config.rpath` unless forced. | [`al2027-autopoint-force`](WORKAROUNDS.md#al2027-autopoint-force) |
| AL2027 | RHEL 10 | `--define "_use_weak_usergroup_deps 1"` | AL2027's `rpm` turns files owned by the `dovecot` user into a hard requirement on `user(dovecot)`. The spec creates its users in `%pre` and ships no `sysusers.d` file, so nothing provides it and the packages couldn't be installed. | [`al2027-weak-usergroup-deps`](WORKAROUNDS.md#al2027-weak-usergroup-deps) |
| AL2027 | RHEL 10 | `systemd` installed before the build | The spec build-requires `systemd-devel`, but AL2027 ships `systemd.pc`, which `configure` reads, in the `systemd` package | [`al2027-systemd-pc`](WORKAROUNDS.md#al2027-systemd-pc) |

## Running it

### Signing keys

Each Amazon Linux release has its own key, shared with [Postfix for Amazon Linux](https://github.com/YasharF/postfix.AmazonLinux). Publish refuses to publish a release unsigned, and checks the secret key against the public key committed here before using it.

| Secret | Holds |
|---|---|
| `AL2023_SIGNING_KEY` | ASCII-armored RSA secret key, for gpg |
| `AL2023_SIGNING_PASSPHRASE` | Its passphrase |
| `AL2027_SIGNING_KEY` | ASCII-armored ML-DSA-65+Ed25519 secret key, for sq |
| `AL2027_SIGNING_PASSPHRASE` | Its passphrase |

[`build/new-al2027-key.sh`](build/new-al2027-key.sh) makes the AL2027 key; see the Postfix repository's README for how to run it. AL2027 has no package that makes post-quantum signatures, so signing uses `sq` from Fedora 44's `sequoia-sq` package, fetched from Fedora's build system and pinned by its SHA-256 in [`build/fetch-sq.sh`](build/fetch-sq.sh). It's unpacked, not installed. This is workaround [`sq-from-fedora`](WORKAROUNDS.md#sq-from-fedora), which says how to swap in AL2027's own `sq` once it has one.

### GitHub Pages

Serve the `gh-pages` branch, from `/`. The first Publish run creates the branch.

### Build locally

```sh
docker run --rm -v "$PWD:/w" -w /w public.ecr.aws/amazonlinux/amazonlinux:2027 \
  ./build/build.sh 2.4.5 2 https://repo.dovecot.org/ce-2.4-latest/rhel/10/SRPMS
```

RPMs land in `out/RPMS`. To build directly on an AL2027 host rather than in a container, set `DOVECOT_BUILD_WORK` to a short directory outside `/var/tmp`, such as `/srv/dv`: AL2027 mounts `/var/tmp` `noexec`, and the tests' Unix socket paths must stay under 108 characters (see [`short-build-path`](WORKAROUNDS.md#short-build-path)).

## License

[LICENSE](LICENSE) covers this repository's own content, the build scripts, spec stub, verify harness and workflows, under the MIT license. It doesn't cover Dovecot: no Dovecot source is included here, and the RPMs are Dovecot's own software, carrying Dovecot's own `COPYING`, `COPYING.MIT` and `COPYING.LGPL`.
