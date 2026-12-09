# WORKAROUND(mariadb-devel-stub): this whole file. See WORKAROUNDS.md.
#
# Build-environment plumbing. Never published.
#
# The Dovecot project's RHEL spec has `BuildRequires: mariadb-devel`, which
# Amazon Linux has no package for. This stub provides that name and pulls in
# mariadb-connector-c-devel, which ships the headers, keeping the Dovecot spec
# unedited and leaving dependency checking on for every other BuildRequires,
# which `rpmbuild --nodeps` would not.

Name:           mariadb-devel-compat
Version:        1
Release:        1%{?dist}
Summary:        Build-only provider of mariadb-devel for Amazon Linux
License:        MIT
BuildArch:      noarch

Provides:       mariadb-devel = %{version}-%{release}
Requires:       mariadb-connector-c-devel

%description
Satisfies `BuildRequires: mariadb-devel` on Amazon Linux by mapping it onto
mariadb-connector-c-devel, which ships the MariaDB client headers, mysql_config
and pkgconfig(libmariadb). Contains no files. Build environment only; this
package is never published or installed on a consumer host.

%files

%changelog
* Tue Dec 08 2026 dovecot.AmazonLinux - 1-1
- Build-only stub.
