#!/bin/sh
# Runs before Pangolin on every start of the app. Reads the settings saved from
# the app page and writes Pangolin's and Traefik's configuration for them:
#
#   BASE_DOMAIN   resources become <name>.<base domain>, the dashboard
#                 pangolin.<base domain>
#   CERTIFICATES  letsencrypt: Traefik requests certificates from Let's Encrypt
#                 with the TLS-ALPN challenge on port 443
#                 selfsigned: a certificate authority kept in the data folder
#                 signs a wildcard certificate for the base domain
#   ACME_EMAIL    contact address given to Let's Encrypt
#
# Until a base domain is saved, Pangolin starts with a placeholder domain that
# nothing can reach, so no admin account can be created on the wrong domain.
set -eu

SETTINGS=/settings/pangolin.conf
CONFIG=/data/config
CERTS="${CONFIG}/traefik/certs"
WG_PORT="${WG_PORT:?}"
WG_CLIENTS_PORT="${WG_CLIENTS_PORT:?}"

mkdir -p "${CONFIG}/db" "${CONFIG}/letsencrypt" "${CONFIG}/traefik" "${CERTS}"

# load <file>: reads and checks the settings in <file>. The page checks them
# too, but the files are in the data folder, so nothing is written from them
# unchecked.
load() {
	BASE_DOMAIN="$(sed -n 's/^BASE_DOMAIN=//p' "$1" 2> /dev/null | head -n 1 | tr -d '\r')"
	CERTIFICATES="$(sed -n 's/^CERTIFICATES=//p' "$1" 2> /dev/null | head -n 1 | tr -d '\r')"
	ACME_EMAIL="$(sed -n 's/^ACME_EMAIL=//p' "$1" 2> /dev/null | head -n 1 | tr -d '\r')"
	[ -n "${BASE_DOMAIN}" ] || return 1
	if ! printf '%s' "${BASE_DOMAIN}" | grep -Eq '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$' \
		|| [ "${#BASE_DOMAIN}" -gt 200 ]; then
		echo "Ignoring ${1}: the base domain isn't a valid domain name" >&2
		return 1
	fi
	case "${CERTIFICATES}" in
		letsencrypt)
			if ! printf '%s' "${ACME_EMAIL}" | grep -Eq '^[A-Za-z0-9._%+-]{1,64}@([A-Za-z0-9-]{1,63}\.)+[A-Za-z]{2,63}$'; then
				echo "Ignoring ${1}: Let's Encrypt needs a valid email address" >&2
				return 1
			fi
			;;
		selfsigned) ACME_EMAIL="" ;;
		*)
			echo "Ignoring ${1}: unknown certificate mode" >&2
			return 1
			;;
	esac
}

# The saved settings, or else the ones the last start applied, so a damaged
# settings file doesn't move existing resources to another domain
configured=true
if ! load "${SETTINGS}" && ! load "${CONFIG}/applied.conf"; then
	configured=false
	BASE_DOMAIN="unconfigured.invalid"
	CERTIFICATES="none"
	ACME_EMAIL=""
fi
DASHBOARD="pangolin.${BASE_DOMAIN}"

# Pangolin: written on every start from the settings. Extra top-level sections
# (for example email: for SMTP) can be kept in settings/config-extra.yml.
cert_resolver=""
[ "${CERTIFICATES}" = letsencrypt ] && cert_resolver="letsencrypt"
cat > "${CONFIG}/config.yml.tmp" << EOF
# Written by the Umbrel app at every start. Change the domain and certificates
# on the app page; put extra sections in settings/config-extra.yml.
gerbil:
    start_port: ${WG_PORT}
    clients_start_port: ${WG_CLIENTS_PORT}
    base_endpoint: "${DASHBOARD}"

app:
    dashboard_url: "https://${DASHBOARD}"
    log_level: "info"
    telemetry:
        anonymous_usage: false

domains:
    domain1:
        base_domain: "${BASE_DOMAIN}"

server:
    cors:
        origins: ["https://${DASHBOARD}"]
        methods: ["GET", "POST", "PUT", "DELETE", "PATCH"]
        allowed_headers: ["X-CSRF-Token", "Content-Type"]
        credentials: false

traefik:
    # Empty when the app signs its own certificates, so routers ask no resolver
    cert_resolver: "${cert_resolver}"

flags:
    require_email_verification: false
    disable_signup_without_invite: true
    disable_user_create_org: false
    allow_raw_resources: true
    # Since 1.29 Pangolin serves its admin API and an MCP server for AI agents
    # on the dashboard's public address unless told not to
    disable_integration_api_on_dashboard: true

mcp:
    enabled: false
EOF
if [ -s /settings/config-extra.yml ]; then
	{ echo; cat /settings/config-extra.yml; } >> "${CONFIG}/config.yml.tmp"
fi
mv "${CONFIG}/config.yml.tmp" "${CONFIG}/config.yml"

# Traefik's static configuration. The one it replaces is kept for this start,
# because Middleware Manager adds the plugins installed from it there.
cp "${CONFIG}/traefik/traefik_config.yml" /tmp/previous-traefik_config.yml 2> /dev/null || true
{
	cat << EOF
providers:
  http:
    endpoint: "http://pangolin:3001/api/v1/traefik-config"
    pollInterval: "5s"
  file:
    filename: "/etc/traefik/dynamic_config.yml"

experimental:
  plugins:
    badger:
      moduleName: "github.com/fosrl/badger"
      version: "v1.8.0"

log:
  level: "INFO"
  format: "common"

entryPoints:
  web:
    address: ":80"
  websecure:
    address: ":443"
    transport:
      respondingTimeouts:
        readTimeout: "30m"
    http:
      encodedCharacters:
        allowEncodedSlash: true
        allowEncodedQuestionMark: true
  # Raw TCP resources. Pangolin uses the entry point named tcp-<port> for a
  # resource on that port, so these are the two the dashboard can use: Bitcoin
  # and Lightning peer connections.
  tcp-8333:
    address: ":8333/tcp"
  tcp-9735:
    address: ":9735/tcp"

serversTransport:
  insecureSkipVerify: true

ping:
  entryPoint: "web"
EOF
	if [ "${CERTIFICATES}" = letsencrypt ]; then
		cat << EOF

# Certificates from Let's Encrypt. The TLS-ALPN challenge arrives on port 443,
# so only HTTPS has to be reachable from the internet.
certificatesResolvers:
  letsencrypt:
    acme:
      tlsChallenge: {}
      email: "${ACME_EMAIL}"
      storage: "/letsencrypt/acme.json"
      caServer: "https://acme-v02.api.letsencrypt.org/directory"
EOF
	fi
} > "${CONFIG}/traefik/traefik_config.yml"

# Traefik's dynamic configuration: the dashboard's own routers
if [ "${CERTIFICATES}" = letsencrypt ]; then
	router_tls='{ certResolver: letsencrypt }'
else
	router_tls='{}'
fi
{
	if [ "${CERTIFICATES}" = selfsigned ]; then
		cat << EOF
tls:
  certificates:
    - certFile: /etc/traefik/certs/site.crt
      keyFile: /etc/traefik/certs/site.key
  stores:
    default:
      defaultCertificate:
        certFile: /etc/traefik/certs/site.crt
        keyFile: /etc/traefik/certs/site.key

EOF
	fi
	cat << EOF
http:
  middlewares:
    badger:
      plugin:
        badger:
          disableForwardAuth: true
    redirect-to-https:
      redirectScheme:
        scheme: https

  routers:
    main-app-router-redirect:
      rule: "Host(\`${DASHBOARD}\`)"
      service: next-service
      entryPoints:
        - web
      middlewares:
        - redirect-to-https
        - badger

    next-router:
      rule: "Host(\`${DASHBOARD}\`) && !PathPrefix(\`/api/v1\`)"
      service: next-service
      entryPoints:
        - websecure
      middlewares:
        - badger
      tls: ${router_tls}

    api-router:
      rule: "Host(\`${DASHBOARD}\`) && PathPrefix(\`/api/v1\`)"
      service: api-service
      entryPoints:
        - websecure
      middlewares:
        - badger
      tls: ${router_tls}

    ws-router:
      rule: "Host(\`${DASHBOARD}\`)"
      service: api-service
      entryPoints:
        - websecure
      middlewares:
        - badger
      tls: ${router_tls}

  services:
    next-service:
      loadBalancer:
        servers:
          - url: "http://pangolin:3002"

    api-service:
      loadBalancer:
        servers:
          - url: "http://pangolin:3000"

tcp:
  serversTransports:
    pp-transport-v1:
      proxyProtocol:
        version: 1
    pp-transport-v2:
      proxyProtocol:
        version: 2
EOF
} > "${CONFIG}/traefik/dynamic_config.yml"

# Traefik keeps Let's Encrypt state here, and Pangolin reads it as JSON
ACME="${CONFIG}/letsencrypt/acme.json"
if [ ! -s "${ACME}" ]; then
	echo '{}' > "${ACME}"
fi
chmod 600 "${ACME}"

if [ "${CERTIFICATES}" = selfsigned ]; then
	# The certificate authority is created once and kept, so clients that trust
	# it keep working when the domain changes
	if [ ! -f "${CERTS}/ca.crt" ]; then
		openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
			-days 3650 -subj "/CN=Pangolin on Umbrel certificate authority" \
			-addext "basicConstraints=critical,CA:TRUE" \
			-addext "keyUsage=critical,keyCertSign,cRLSign" \
			-keyout "${CERTS}/ca.key" -out "${CERTS}/ca.crt" 2> /dev/null
	fi
	# A new certificate when there is none, the domain changed or it expires
	# within 30 days
	if [ ! -f "${CERTS}/site.crt" ] || [ "$(cat "${CERTS}/domain" 2> /dev/null)" != "${BASE_DOMAIN}" ] \
		|| ! openssl x509 -checkend 2592000 -noout -in "${CERTS}/site.crt" > /dev/null 2>&1; then
		openssl req -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
			-subj "/CN=${BASE_DOMAIN}" -keyout "${CERTS}/site.key" -out "${CERTS}/site.csr" 2> /dev/null
		printf 'subjectAltName=DNS:%s,DNS:*.%s\nbasicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=serverAuth\n' \
			"${BASE_DOMAIN}" "${BASE_DOMAIN}" > "${CERTS}/site.ext"
		openssl x509 -req -in "${CERTS}/site.csr" -CA "${CERTS}/ca.crt" -CAkey "${CERTS}/ca.key" \
			-CAcreateserial -days 397 -extfile "${CERTS}/site.ext" -out "${CERTS}/site.crt" 2> /dev/null
		rm -f "${CERTS}/site.csr" "${CERTS}/site.ext"
		echo "${BASE_DOMAIN}" > "${CERTS}/domain"
	fi
	chmod 600 "${CERTS}/ca.key" "${CERTS}/site.key"
fi

# Optional integrations chosen on the app page. With none enabled this changes
# nothing above.
node /opt/umbrel/integrations.js apply /tmp/previous-traefik_config.yml

# What this start applied, for the app page to compare with the saved settings
if [ "${configured}" = true ]; then
	printf 'BASE_DOMAIN=%s\nCERTIFICATES=%s\nACME_EMAIL=%s\n' "${BASE_DOMAIN}" "${CERTIFICATES}" "${ACME_EMAIL}" > "${CONFIG}/applied.conf.tmp"
else
	: > "${CONFIG}/applied.conf.tmp"
fi
mv "${CONFIG}/applied.conf.tmp" "${CONFIG}/applied.conf"

echo "Configured for ${DASHBOARD} (certificates: ${CERTIFICATES})"
