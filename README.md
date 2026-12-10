# Dovecot for Amazon Linux

Current Dovecot Community Edition releases as signed RPMs for Amazon Linux 2023 and Amazon Linux 2027, for `x86_64` and `aarch64`.

These builds are for servers that want the latest features and bug fixes from the Dovecot project. A Linux distribution usually freezes Dovecot at one version for its whole life, and backports security fixes but few other bug fixes. On Amazon Linux:

- AL2027 ships Dovecot 2.4, built without Flatcurve full-text search (Xapian), Snowball stemming and Lua.
- AL2023 ships Dovecot 2.3, which is end of life. Features such as Flatcurve full-text search aren't available in a form the Dovecot project supports.

The Dovecot project publishes RPMs for RHEL, but not for Amazon Linux. These repositories rebuild the project's RHEL source packages for each Amazon Linux release, usually within a day of each Dovecot release.

## Install

Before installing:

- If Amazon Linux's `dovecot-pigeonhole` is installed, remove it with `dnf remove dovecot-pigeonhole`. AL2023 and AL2027 both ship it, and it conflicts with this repository's `dovecot-sieve`.
- On AL2023, Dovecot 2.4 won't read your Dovecot 2.3 configuration. See the [2.3 to 2.4 upgrade guide](https://doc.dovecot.org/latest/installation/upgrade/2.3-to-2.4.html).

`dovecot-flatcurve` needs Xapian, which Amazon Linux has only in its SPAL repository. If you don't need `dovecot-flatcurve`, skip `spal-release`.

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

## Signing

| Release | Key                                                                                                                                                                                                                                   |
| ------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| AL2023  | [`RPM-GPG-KEY-yasharf-al2023`](https://yasharf.github.io/dovecot.AmazonLinux/RPM-GPG-KEY-yasharf-al2023), RSA-4096, fingerprint `777625EB8DD729DED69AFAE51AC59EAA21B89A3C`                                                            |
| AL2027  | [`RPM-GPG-KEY-yasharf-al2027`](https://yasharf.github.io/dovecot.AmazonLinux/RPM-GPG-KEY-yasharf-al2027), post-quantum ML-DSA-65+Ed25519 (OpenPGP v6), fingerprint `18EF05EE60126EF5154EEB2A59884431DEF6A20C9A3F94B98F95A0BBA7FC2ACD` |

**Temporary:** a bug in librepo ([librepo#433](https://github.com/rpm-software-management/librepo/issues/433)) stops `dnf` from checking post-quantum signatures on repository metadata. Until it's fixed, the `.repo` files don't ask `dnf` to check the metadata signature. `dnf` still checks every package's signature.

## Choosing a version

There's one repository per Dovecot series: 2.4, 2.5, and so on. `dnf upgrade` moves you within your series, for example from 2.4.5 to 2.4.6, but never to 2.5. To move to a new series, read its release notes and upgrade guide, then swap the `.repo` file.

Older builds stay installable. `dnf list --showduplicates dovecot` lists them, and `dnf install dovecot-2:2.4.5-2` installs one.

## What's built

- The two newest Dovecot series that are still maintained.
- Every new release in those series, usually within a day.
- AL2023 and AL2027, for `x86_64` and `aarch64`. When a newer Amazon Linux comes out, the previous one keeps getting builds for at least a year.

A series stops getting builds when a newer series replaces it, or when the Dovecot project stops maintaining it. Plan to move to a new series within a few months of its release. Once a series stops getting builds, its packages may later be removed.

## How it's built

Four GitHub Actions workflows run in a chain:

| Workflow      | What it does                                                                                                                                                                                                                       |
| ------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `watch.yml`   | Runs daily and looks on repo.dovecot.org for new releases and new series                                                                                                                                                           |
| `build.yml`   | Builds the core and Sieve source packages for each Amazon Linux release and architecture, in an Amazon Linux container, and runs Dovecot's full test suite (`make check`)                                                          |
| `verify.yml`  | Installs the packages in clean containers and tests them with real clients: IMAP with `imaptest`, POP3 and submission, all over TLS with set cipher lists and post-quantum key exchange; Flatcurve search, including indexing at delivery and the language filters; LMTP with Sieve before, after and per-user scripts; ManageSieve; SNI; the LMTP and auth sockets an MTA uses; that every subpackage's files link and its modules load; and delivery from this project's Postfix |
| `publish.yml` | Signs the packages and the repository metadata, then installs from the new repository before and after uploading it. If the install after the upload fails, the upload is undone, and the next Watch run builds the release again. |

A release is published only after it passes on every architecture.

### Changes to Dovecot's specs

The Dovecot source isn't changed, and the Sieve spec is used as is. Builds of the core spec differ in these ways:

| Release | Source packages | Change                                                                                                           | Why                                                                                                                                 |
| ------- | --------------- | ---------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Both    |                 | A build-only package, [`build/mariadb-devel-stub.spec`](build/mariadb-devel-stub.spec), provides `mariadb-devel` | Amazon Linux has no `mariadb-devel`. The stub pulls in `mariadb-connector-c-devel`, which has the same headers. It isn't published. |
| AL2023  | RHEL 9          | Three `sed` lines turn off libunwind in the core spec. This is the only edit to a spec.                          | AL2023's libunwind breaks Dovecot's crash backtraces and `make check`                                                               |
| AL2027  | RHEL 10         | `AUTOPOINT="autopoint --force"` in the build environment                                                         | AL2027's gettext won't replace the tarball's older `build-aux/config.rpath` unless forced                                           |
| AL2027  | RHEL 10         | `--define "_use_weak_usergroup_deps 1"`                                                                          | Without it, the packages require `user(dovecot)`, which no package provides, so they can't be installed                             |
| AL2027  | RHEL 10         | `systemd` installed before the build                                                                             | `configure` needs `systemd.pc`, which AL2027 ships in `systemd`, not in the `systemd-devel` the spec asks for                       |

## License

[LICENSE](LICENSE) covers this repository's own files, under the MIT license. It doesn't cover Dovecot. No Dovecot source is in this repository, and each RPM carries Dovecot's own `COPYING`, `COPYING.MIT` and `COPYING.LGPL`.
