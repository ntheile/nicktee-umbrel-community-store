#!/bin/sh
# Runs the site connector with the settings saved from the app page, and
# restarts it whenever those settings change.
set -u

DATA=/data
CONF="${DATA}/site.conf"
CA="${DATA}/ca.crt"
RUN="${DATA}/run"
LOG="${RUN}/site.log"
export HEALTH_FILE="${RUN}/healthy"

mkdir -p "${RUN}"

# conf_value <name>: a value from site.conf, which the page writes as NAME='value'
# with values it has checked. The file is read, never run.
conf_value() {
	sed -n "s/^$1='\([A-Za-z0-9:/.-]*\)'\$/\1/p" "${CONF}" | head -n 1
}

settings_version() {
	cat "${CONF}" "${CA}" 2> /dev/null | sha256sum
}

stop_connector() {
	[ -n "${pid:-}" ] && kill "${pid}" 2> /dev/null && wait "${pid}" 2> /dev/null
	rm -f "${HEALTH_FILE}"
}

trap 'stop_connector; exit 0' TERM INT

while true; do
	rm -f "${HEALTH_FILE}"
	if [ ! -s "${CONF}" ]; then
		echo "Waiting for settings from the app page" > "${LOG}"
		sleep 2
		continue
	fi

	SITE_ID="$(conf_value SITE_ID)"
	SITE_SECRET="$(conf_value SITE_SECRET)"
	PANGOLIN_ENDPOINT="$(conf_value PANGOLIN_ENDPOINT)"
	server_ip="$(conf_value SERVER_IP)"
	export SITE_ID SITE_SECRET PANGOLIN_ENDPOINT

	# A server that isn't reachable at its public address from here: point its
	# hostname at the given address
	host="$(echo "${PANGOLIN_ENDPOINT}" | sed -E 's|^https?://||; s|[:/].*$||')"
	grep -v '# pangolin-site$' /etc/hosts > /tmp/hosts
	[ -n "${server_ip}" ] && echo "${server_ip} ${host} # pangolin-site" >> /tmp/hosts
	cat /tmp/hosts > /etc/hosts

	# A server with its own certificate authority
	rm -f /usr/local/share/ca-certificates/pangolin-site.crt
	[ -s "${CA}" ] && cp "${CA}" /usr/local/share/ca-certificates/pangolin-site.crt
	update-ca-certificates > /dev/null 2>&1

	version="$(settings_version)"
	echo "Starting the site connector for ${PANGOLIN_ENDPOINT}" > "${LOG}"
	pangolin-cli up site >> "${LOG}" 2>&1 &
	pid=$!

	while kill -0 "${pid}" 2> /dev/null; do
		sleep 2
		if [ "$(settings_version)" != "${version}" ]; then
			echo "Settings changed, restarting" >> "${LOG}"
			break
		fi
		# Keep the log the page shows from growing without bound
		[ "$(wc -c < "${LOG}")" -gt 262144 ] && tail -n 200 "${LOG}" > "${LOG}.tmp" && cat "${LOG}.tmp" > "${LOG}" && rm -f "${LOG}.tmp"
	done

	stop_connector
	unset SITE_SECRET
	sleep 2
done
