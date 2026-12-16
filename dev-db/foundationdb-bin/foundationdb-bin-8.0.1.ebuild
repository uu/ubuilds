# Copyright 2026 Gentoo Authors
# Distributed under the terms of the GNU General Public License v2

EAPI=8

inherit multilib systemd unpacker

DESCRIPTION="Distributed transactional key-value store (upstream binaries)"
HOMEPAGE="https://www.foundationdb.org/"
SRC_URI="
	amd64? (
		https://github.com/apple/foundationdb/releases/download/${PV}/foundationdb-clients_${PV}-1_amd64.deb
		server? (
			https://github.com/apple/foundationdb/releases/download/${PV}/foundationdb-server_${PV}-1_amd64.deb
		)
	)
	arm64? (
		https://github.com/apple/foundationdb/releases/download/${PV}/foundationdb-clients_${PV}-1_aarch64.deb
		server? (
			https://github.com/apple/foundationdb/releases/download/${PV}/foundationdb-server_${PV}-1_aarch64.deb
		)
	)
"

S="${WORKDIR}"
LICENSE="Apache-2.0"
SLOT="0/${PV}"
KEYWORDS="~amd64 ~arm64"
IUSE="+server"

# Upstream builds these binaries. They are already stripped, and a second
# strip pass trips over the build-attribute notes in the 8.0.1 objects.
RESTRICT="strip"
QA_PREBUILT="*"

RDEPEND="
	acct-group/foundationdb
	acct-user/foundationdb
	>=sys-libs/glibc-2.34
	sys-libs/zlib
	server? ( dev-lang/python )
"
IDEPEND="
	acct-group/foundationdb
	acct-user/foundationdb
"

foundationdb-bin_check_avx() {
	use amd64 || return 0
	[[ -r /proc/cpuinfo ]] || return 0
	if ! grep -q -w avx /proc/cpuinfo; then
		ewarn "The official ${PV} amd64 binaries are compiled with AVX."
		ewarn "This CPU does not advertise AVX. fdbcli and fdbserver can die with SIGILL."
	fi
}

foundationdb-bin_ensure_cluster() {
	local cluster="${EROOT}/etc/foundationdb/fdb.cluster"

	if [[ -e ${cluster} ]]; then
		return 0
	fi

	if [[ -n ${ROOT} && ${ROOT} != / ]]; then
		ewarn "No cluster file was created under ROOT=${ROOT}."
		ewarn "On the target system, create ${cluster} before starting FoundationDB."
		return 0
	fi

	if [[ ${EUID} -ne 0 ]]; then
		ewarn "Not creating ${cluster} because this emerge is not running as root."
		return 0
	fi

	local description id
	description=$(od -An -N6 -tx1 /dev/urandom | tr -d '[:space:]') || die
	id=$(od -An -N6 -tx1 /dev/urandom | tr -d '[:space:]') || die
	printf '%s:%s@127.0.0.1:4500\n' "${description}" "${id}" > "${cluster}" || die
	chown foundationdb:foundationdb "${cluster}" || die
	chmod 0664 "${cluster}" || die

	elog "Created a new cluster file: ${cluster}"
	elog "It describes an empty local database. Start the service, then initialize it once:"
	elog "  fdbcli --exec 'configure new single memory'"
	elog "That command erases an existing database at this cluster file. Do not run it"
	elog "if this host is joining a cluster that already has data; install that cluster's"
	elog "fdb.cluster instead."
}

pkg_pretend() {
	foundationdb-bin_check_avx
}

src_install() {
	local libdir="/usr/$(get_libdir)"

	dolib.so usr/lib/libfdb_c.so usr/lib/libfdb_c_shim.so

	dobin usr/bin/fdbcli usr/bin/fdbbackup
	dosym fdbbackup /usr/bin/backup_agent
	dosym fdbbackup /usr/bin/dr_agent
	dosym fdbbackup /usr/bin/fdbdr
	dosym fdbbackup /usr/bin/fdbrestore

	insinto /usr/include/foundationdb
	doins usr/include/foundationdb/*

	sed -e "s|^libdir=.*|libdir=${libdir}|" \
		-i usr/lib/pkgconfig/foundationdb-client.pc || die
	insinto "${libdir}/pkgconfig"
	doins usr/lib/pkgconfig/foundationdb-client.pc

	# The CMake package walks five directories up from its own file to the
	# prefix, which still lands on / when the files live under lib64. The
	# library path inside the imported target is absolute and must follow libdir.
	sed -e "s|/usr/lib/libfdb_c|${libdir}/libfdb_c|g" \
		-i usr/lib/cmake/FoundationDB-Client/FoundationDB-Client-release.cmake || die
	insinto "${libdir}/cmake/FoundationDB-Client"
	doins usr/lib/cmake/FoundationDB-Client/*

	# Default directory mode is 0755. Restrictive modes are applied in
	# pkg_preinst to the leaf only: install -d would otherwise stamp the
	# same mode onto parent directories in the image.
	keepdir /etc/foundationdb

	if use server; then
		dosbin usr/sbin/fdbmonitor usr/sbin/fdbserver

		exeinto /usr/lib/foundationdb
		doexe usr/lib/foundationdb/make_public.py

		insinto /etc/foundationdb
		doins etc/foundationdb/foundationdb.conf

		newinitd "${FILESDIR}/foundationdb.initd" foundationdb
		newconfd "${FILESDIR}/foundationdb.confd" foundationdb
		systemd_dounit "${FILESDIR}/foundationdb.service"

		keepdir /var/lib/foundationdb/data
		keepdir /var/log/foundationdb
	fi
}

pkg_preinst() {
	fowners foundationdb:foundationdb /etc/foundationdb || die
	fperms 0775 /etc/foundationdb || die

	if use server; then
		fowners foundationdb:foundationdb \
			/var/lib/foundationdb \
			/var/lib/foundationdb/data \
			/var/log/foundationdb || die
		fperms 0700 \
			/var/lib/foundationdb \
			/var/lib/foundationdb/data \
			/var/log/foundationdb || die
	fi
}

pkg_postinst() {
	foundationdb-bin_check_avx
	if use server; then
		foundationdb-bin_ensure_cluster
		elog "Start FoundationDB with OpenRC: rc-service foundationdb start"
		elog "or with systemd: systemctl start foundationdb"
		elog "The default process listens on 127.0.0.1:4500 and stores data under"
		elog "/var/lib/foundationdb/data. The memory storage engine keeps the"
		elog "database in RAM and uses the disk for the transaction log."
	else
		elog "Client libraries are installed. Copy the cluster's fdb.cluster to"
		elog "/etc/foundationdb/fdb.cluster. The client and the server must be the same version."
	fi
}
