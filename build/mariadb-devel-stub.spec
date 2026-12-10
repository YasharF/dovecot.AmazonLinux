# WORKAROUND(mariadb-devel-stub): the whole file. Used only for building, and
# never published.
#
# Dovecot's spec needs mariadb-devel to build, and Amazon Linux has no such
# package. This stub provides the name and pulls in mariadb-connector-c-devel,
# which has the headers. Dovecot's spec stays unedited, and dnf builddep still
# checks every other build requirement.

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
package is never published or installed on a user's host.

%files

%changelog
* Tue Dec 08 2026 dovecot.AmazonLinux - 1-1
- Build-only stub.
