// Optional integrations for Pangolin on Umbrel: Traefik plugins and the
// services some of them need. The app page saves the choices with this module,
// and the init container applies them at every start:
//
//   node integrations.js apply <previous traefik_config.yml>
//
// With nothing enabled it leaves the files init.sh wrote exactly as they are.
// No key or token is ever made up here. An integration that needs one stays off
// until it has been entered on the page.
const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')

// Versions checked together with the Traefik version in docker-compose.yml.
// Sablier's plugin needs Traefik 3.8 from v1.6.0 on, so it stays on v1.5.1.
const PLUGINS = {
	crowdsec: {moduleName: 'github.com/maxlerebourg/crowdsec-bouncer-traefik-plugin', version: 'v1.8.5'},
	geoblock: {moduleName: 'github.com/PascalMinder/geoblock', version: 'v0.3.9'},
	modsecurity: {moduleName: 'github.com/madebymode/traefik-modsecurity-plugin', version: 'v1.7.1'},
	'traefik-oidc-auth': {moduleName: 'github.com/sevensolutions/traefik-oidc-auth', version: 'v0.25.1'},
	fail2ban: {moduleName: 'github.com/tomMoulard/fail2ban', version: 'v0.11.1'},
	souin: {moduleName: 'github.com/darkweak/souin', version: 'v1.7.10'},
	sablier: {moduleName: 'github.com/sablierapp/sablier-traefik-plugin', version: 'v1.5.1'},
}

// Addresses that CrowdSec, GeoBlock and Fail2Ban never block: loopback and
// private networks. Some routers replace visitors' addresses with their own,
// and banning the router would lock everyone out.
const PRIVATE_RANGES = ['127.0.0.0/8', '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '::1/128', 'fc00::/7']

const GEO_DATABASE = 'GeoLite2-Country.mmdb'

const DEFAULTS = {
	crowdsec: {enabled: false, scope: 'all', bouncerKey: '', appsec: true, community: false},
	geo: {mode: 'off', scope: 'all', list: 'allow', countries: []},
	middlewareManager: {enabled: false, adminToken: ''},
	modsecurity: {enabled: false},
	oidc: {enabled: false, providerUrl: '', clientId: '', clientSecret: '', sessionSecret: '', scopes: ['openid', 'profile', 'email']},
	fail2ban: {enabled: false, scope: 'all', maxRetry: 10, findTime: '10m', banTime: '3h', statusCodes: '401,403'},
	souin: {enabled: false, ttl: '60s'},
	sablier: {enabled: false, sessionDuration: '10m', groups: []},
}

// Never sent to the browser; the page only learns whether each one is set
const SECRETS = {
	crowdsec: ['bouncerKey'],
	middlewareManager: ['adminToken'],
	oidc: ['clientSecret', 'sessionSecret'],
}

const NAMES = {
	crowdsec: 'CrowdSec',
	geo: 'Geo-blocking',
	middlewareManager: 'Middleware Manager',
	modsecurity: 'ModSecurity',
	oidc: 'OIDC Authentication',
	fail2ban: 'Fail2Ban',
	souin: 'Souin',
	sablier: 'Sablier',
}

const DURATION = /^[1-9][0-9]{0,4}(s|m|h)$/
const STATUS_CODES = /^[1-5][0-9]{2}(-[1-5][0-9]{2})?(,[1-5][0-9]{2}(-[1-5][0-9]{2})?)*$/
const CONTAINER = /^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$/
const PRINTABLE = /^[\x21-\x7e]+$/

// normalize <input>: known fields only, each with the type of its default
function normalize(input) {
	const settings = structuredClone(DEFAULTS)
	for (const [section, defaults] of Object.entries(DEFAULTS)) {
		const given = input && typeof input === 'object' ? input[section] : undefined
		if (!given || typeof given !== 'object') continue
		for (const [key, fallback] of Object.entries(defaults)) {
			const value = given[key]
			if (value === undefined || value === null) continue
			if (typeof fallback === 'boolean') settings[section][key] = value === true
			else if (typeof fallback === 'number') settings[section][key] = Number(value)
			else if (typeof fallback === 'string') settings[section][key] = String(value).trim()
			else if (Array.isArray(value)) settings[section][key] = value
		}
	}
	settings.geo.countries = settings.geo.countries.map((code) => String(code).trim().toUpperCase()).filter(Boolean)
	settings.oidc.scopes = settings.oidc.scopes.map((scope) => String(scope).trim()).filter(Boolean)
	settings.sablier.groups = settings.sablier.groups
		.filter((group) => group && typeof group === 'object')
		.map((group) => ({
			name: String(group.name ?? '').trim(),
			containers: (Array.isArray(group.containers) ? group.containers : []).map((name) => String(name).trim()).filter(Boolean),
		}))
	return settings
}

// problem <section> <settings>: why the section can't be enabled as it is, or null
function problem(section, settings) {
	const own = settings[section]
	const manager = settings.middlewareManager.enabled
	// Traefik renders its dynamic file as a Go template before reading it
	if (JSON.stringify(own).includes('{{')) return 'Values can\'t contain "{{"'
	if (own.scope !== undefined && !['all', 'selected'].includes(own.scope)) return 'Choose where it applies'
	if (own.scope === 'selected' && !manager) return 'Applying it to selected resources needs Middleware Manager'
	switch (section) {
		case 'crowdsec':
			if (own.bouncerKey.length < 16 || !PRINTABLE.test(own.bouncerKey)) return 'Enter a bouncer key of at least 16 characters, without spaces'
			return null
		case 'geo':
			if (own.mode !== 'plugin') return ['off', 'native'].includes(own.mode) ? null : 'Choose a kind of geo-blocking'
			if (!['allow', 'block'].includes(own.list)) return 'Choose whether the countries are allowed or blocked'
			if (own.countries.length === 0) return 'Enter at least one country code'
			if (!own.countries.every((code) => /^[A-Z]{2}$/.test(code))) return 'Country codes have two letters, such as DE or US'
			return null
		case 'middlewareManager':
			if (own.adminToken.length < 16 || !PRINTABLE.test(own.adminToken)) return 'Enter an admin token of at least 16 characters, without spaces'
			return null
		case 'modsecurity':
			return manager ? null : 'It is added to resources one by one, which needs Middleware Manager'
		case 'oidc': {
			if (!manager) return 'It is added to resources one by one, which needs Middleware Manager'
			let url
			try {
				url = new URL(own.providerUrl)
			} catch {
				return 'Enter the address of your identity provider, such as https://id.example.com'
			}
			if (!['https:', 'http:'].includes(url.protocol) || url.username || url.password) return 'The provider address must start with https:// or http://'
			if (!PRINTABLE.test(own.clientId)) return 'Enter the client ID'
			if (!PRINTABLE.test(own.clientSecret)) return 'Enter the client secret'
			if (own.sessionSecret.length !== 32 || !PRINTABLE.test(own.sessionSecret)) return 'The session secret must be exactly 32 characters, without spaces'
			// The plugin replaces ${NAME} with environment variables
			if ([own.providerUrl, own.clientId, own.clientSecret, own.sessionSecret].some((value) => value.includes('${'))) return 'Values can\'t contain "${"'
			if (own.scopes.length === 0 || !own.scopes.every((scope) => PRINTABLE.test(scope))) return 'Enter the scopes to request'
			if (!own.scopes.includes('openid')) return 'The scopes must include openid'
			return null
		}
		case 'fail2ban':
			if (!Number.isInteger(own.maxRetry) || own.maxRetry < 2 || own.maxRetry > 1000) return 'The number of failures must be from 2 to 1000'
			if (!DURATION.test(own.findTime) || !DURATION.test(own.banTime)) return 'Times look like 30s, 10m or 3h'
			if (!STATUS_CODES.test(own.statusCodes)) return 'Status codes look like 401,403 or 400-499'
			return null
		case 'souin':
			if (!manager) return 'It is added to resources one by one, which needs Middleware Manager'
			return DURATION.test(own.ttl) ? null : 'Times look like 30s, 10m or 3h'
		case 'sablier': {
			if (!manager) return 'It is added to resources one by one, which needs Middleware Manager'
			if (!DURATION.test(own.sessionDuration)) return 'Times look like 30s, 10m or 3h'
			if (own.groups.length === 0) return 'Enter at least one group of containers'
			const seen = new Set()
			for (const group of own.groups) {
				if (!/^[a-z0-9]([a-z0-9-]{0,40}[a-z0-9])?$/.test(group.name)) return 'Group names use small letters, digits and dashes'
				if (seen.has(group.name)) return `The group ${group.name} is listed twice`
				seen.add(group.name)
				if (group.containers.length === 0) return `Enter at least one container for ${group.name}`
				for (const name of group.containers) {
					if (!CONTAINER.test(name)) return `${name} isn't a container name`
					if (name.startsWith('nicktee-pangolin_')) return "Sablier can't stop Pangolin's own containers"
				}
			}
			return null
		}
	}
	return null
}

function isEnabled(section, settings) {
	return section === 'geo' ? settings.geo.mode !== 'off' : settings[section].enabled
}

// validate <settings>: the first problem among the enabled sections, or null
function validate(settings) {
	for (const section of Object.keys(DEFAULTS)) {
		if (!isEnabled(section, settings)) continue
		const reason = problem(section, settings)
		if (reason) return `${NAMES[section]}: ${reason}`
	}
	return null
}

// usable <settings>: the settings with every section that has a problem turned
// off, for a file that was edited by hand
function usable(settings, warn = () => {}) {
	const result = structuredClone(settings)
	const turnOff = (section) => {
		if (section === 'geo') result.geo.mode = 'off'
		else result[section].enabled = false
	}
	// Middleware Manager first, since others depend on it
	for (const section of ['middlewareManager', ...Object.keys(DEFAULTS).filter((name) => name !== 'middlewareManager')]) {
		if (!isEnabled(section, result)) continue
		const reason = problem(section, result)
		if (!reason) continue
		warn(`${NAMES[section]} is left off. ${reason}`)
		turnOff(section)
	}
	return result
}

// services <settings>: words for exports.sh, which turns them into the compose
// profiles to start and the options of their services
function services(settings) {
	const list = []
	if (settings.crowdsec.enabled) list.push('crowdsec')
	if (settings.crowdsec.enabled && settings.crowdsec.community) list.push('crowdsec-community')
	if (settings.middlewareManager.enabled) list.push('middleware-manager')
	if (settings.modsecurity.enabled) list.push('modsecurity')
	if (settings.sablier.enabled) list.push('sablier')
	return list
}

function redact(settings) {
	const result = structuredClone(settings)
	for (const [section, keys] of Object.entries(SECRETS)) {
		for (const key of keys) {
			result[section][`${key}Set`] = result[section][key] !== ''
			delete result[section][key]
		}
	}
	return result
}

// An empty secret means "keep the one that is saved"
function keepSecrets(settings, saved) {
	for (const [section, keys] of Object.entries(SECRETS)) {
		for (const key of keys) settings[section][key] ||= saved[section][key]
	}
	return settings
}

function read(file) {
	let text
	try {
		text = fs.readFileSync(file, 'utf8')
	} catch {
		return normalize({})
	}
	return normalize(JSON.parse(text))
}

function fingerprint(settings) {
	return crypto.createHash('sha256').update(JSON.stringify(settings)).digest('hex')
}

// middlewares <settings>: Traefik middlewares by name, for the file provider.
// Other providers refer to them as <name>@file.
function middlewares(settings) {
	const result = {}
	const {crowdsec, geo, modsecurity, oidc, fail2ban, souin, sablier} = settings
	if (crowdsec.enabled) {
		result.crowdsec = {
			plugin: {
				crowdsec: {
					enabled: true,
					logLevel: 'INFO',
					crowdsecMode: 'live',
					defaultDecisionSeconds: 15,
					crowdsecLapiScheme: 'http',
					crowdsecLapiHost: 'crowdsec:8080',
					crowdsecLapiKeyFile: '/etc/traefik/crowdsec-bouncer.key',
					crowdsecAppsecEnabled: crowdsec.appsec,
					crowdsecAppsecHost: 'crowdsec:7422',
					clientTrustedIPs: PRIVATE_RANGES,
				},
			},
		}
	}
	if (geo.mode === 'plugin') {
		result.geoblock = {
			plugin: {
				geoblock: {
					silentStartUp: false,
					allowLocalRequests: true,
					logLocalRequests: false,
					logAllowedRequests: false,
					logApiRequests: false,
					api: 'https://get.geojs.io/v1/ip/country/{ip}',
					apiTimeoutMs: 750,
					cacheSize: 1000,
					forceMonthlyUpdate: true,
					allowUnknownCountries: false,
					unknownCountryApiResponse: 'nil',
					blackListMode: geo.list === 'block',
					countries: geo.countries,
				},
			},
		}
	}
	if (fail2ban.enabled) {
		result.fail2ban = {
			plugin: {
				fail2ban: {
					logLevel: 'INFO',
					allowlist: {ip: PRIVATE_RANGES},
					// One jail for every resource, kept when the app restarts
					jail: [{type: 'inMemory', configuration: {path: '/var/lib/fail2ban/jail.csv'}}],
					rules: {
						enabled: true,
						bantime: fail2ban.banTime,
						findtime: fail2ban.findTime,
						maxretry: fail2ban.maxRetry,
						statuscode: fail2ban.statusCodes,
					},
				},
			},
		}
	}
	if (modsecurity.enabled) {
		result.modsecurity = {
			plugin: {
				modsecurity: {
					modSecurityUrl: 'http://modsecurity:8080',
					timeoutMillis: 5000,
					strictWAF: true,
					// ModSecurity's own limit in the image
					maxBodySize: 13107200,
				},
			},
		}
	}
	if (oidc.enabled) {
		result.oidc = {
			plugin: {
				'traefik-oidc-auth': {
					LogLevel: 'WARN',
					Secret: oidc.sessionSecret,
					Provider: {Url: oidc.providerUrl, ClientId: oidc.clientId, ClientSecret: oidc.clientSecret, UsePkce: true},
					Scopes: oidc.scopes,
				},
			},
		}
	}
	if (souin.enabled) {
		result.souin = {
			plugin: {
				souin: {
					default_cache: {
						ttl: souin.ttl,
						allowed_http_verbs: ['GET', 'HEAD'],
						// Part of the cache key, so a signed-in visitor's pages are never
						// answered to someone else
						key: {headers: ['Cookie', 'Authorization']},
					},
					log_level: 'warn',
				},
			},
		}
	}
	if (sablier.enabled) {
		for (const group of sablier.groups) {
			result[`sablier-${group.name}`] = {
				plugin: {
					sablier: {
						sablierUrl: 'http://sablier:10000',
						group: group.name,
						sessionDuration: sablier.sessionDuration,
						dialTimeout: '2s',
						dynamic: {displayName: group.name},
						blocking: {timeout: '1m'},
					},
				},
			}
		}
	}
	return result
}

// Middlewares that run for every request on the HTTPS port, the dashboard and
// site connectors included
function globalMiddlewares(settings) {
	const list = []
	if (settings.crowdsec.enabled && settings.crowdsec.scope === 'all') list.push('crowdsec@file')
	if (settings.geo.mode === 'plugin' && settings.geo.scope === 'all') list.push('geoblock@file')
	if (settings.fail2ban.enabled && settings.fail2ban.scope === 'all') list.push('fail2ban@file')
	return list
}

function plugins(settings) {
	const names = []
	if (settings.crowdsec.enabled) names.push('crowdsec')
	if (settings.geo.mode === 'plugin') names.push('geoblock')
	if (settings.modsecurity.enabled) names.push('modsecurity')
	if (settings.oidc.enabled) names.push('traefik-oidc-auth')
	if (settings.fail2ban.enabled) names.push('fail2ban')
	if (settings.souin.enabled) names.push('souin')
	if (settings.sablier.enabled) names.push('sablier')
	return Object.fromEntries(names.map((name) => [name, PLUGINS[name]]))
}

// What CrowdSec needs from Traefik's log and nothing more. Credentials and
// cookies are never written.
const ACCESS_LOG = {
	filePath: '/var/log/traefik/access.log',
	format: 'json',
	fields: {
		defaultMode: 'drop',
		names: Object.fromEntries(
			['ClientAddr', 'ClientHost', 'RequestMethod', 'RequestPath', 'RequestProtocol', 'RequestHost', 'DownstreamStatus', 'DownstreamContentSize', 'Duration', 'ServiceName', 'RouterName', 'StartUTC'].map((name) => [name, 'keep']),
		),
		headers: {defaultMode: 'drop', names: {'User-Agent': 'keep'}},
	},
}

function write(file, text, mode = 0o644) {
	fs.mkdirSync(path.dirname(file), {recursive: true})
	fs.writeFileSync(`${file}.tmp`, text, {mode})
	fs.chmodSync(`${file}.tmp`, mode)
	fs.renameSync(`${file}.tmp`, file)
}

function apply({settingsDir = '/settings', configDir = '/data/config', dataDir = '/data/integrations', previousStatic} = {}) {
	const yaml = require('/app/node_modules/js-yaml')
	const log = (message) => console.log(`Integrations: ${message}`)
	const traefikDir = path.join(configDir, 'traefik')
	const keyFile = path.join(traefikDir, 'crowdsec-bouncer.key')
	const appliedFile = path.join(configDir, 'integrations-applied')
	const secretsDir = path.join(dataDir, 'crowdsec/secrets')
	const tokenFile = path.join(dataDir, 'middleware-manager/secrets/admin_token')
	const groupsFile = path.join(dataDir, 'sablier/groups.json')

	let saved
	try {
		saved = read(path.join(settingsDir, 'integrations.json'))
	} catch {
		log('integrations.json is not valid JSON, so every integration is off')
		saved = normalize({})
	}
	const settings = usable(saved, log)

	const databaseUpload = path.join(settingsDir, GEO_DATABASE)
	const database = path.join(configDir, GEO_DATABASE)
	if (settings.geo.mode === 'native' && !fs.existsSync(databaseUpload)) {
		log('Geo-blocking is left off. Upload a GeoLite2 Country database on the app page first')
		settings.geo.mode = 'off'
	}

	const active = Object.keys(DEFAULTS).filter((section) => isEnabled(section, settings))
	if (active.length === 0) {
		for (const file of [keyFile, appliedFile, database, tokenFile, groupsFile]) fs.rmSync(file, {force: true})
		fs.rmSync(secretsDir, {recursive: true, force: true})
		return settings
	}

	const load = (file) => yaml.load(fs.readFileSync(file, 'utf8'))
	const dump = (file, value, mode) =>
		write(file, `# Written by the Umbrel app at every start, from the settings on the app page.\n${yaml.dump(value, {lineWidth: -1, noRefs: true})}`, mode)

	// Pangolin's own country rules
	if (settings.geo.mode === 'native') {
		fs.copyFileSync(databaseUpload, database)
		const file = path.join(configDir, 'config.yml')
		const config = load(file)
		config.server.maxmind_db_path = `./config/${GEO_DATABASE}`
		dump(file, config)
	} else {
		fs.rmSync(database, {force: true})
	}

	// Traefik's static configuration
	const staticFile = path.join(traefikDir, 'traefik_config.yml')
	const config = load(staticFile)
	if (settings.middlewareManager.enabled) {
		config.providers.http.endpoint = 'http://middleware-manager:3456/api/v1/traefik-config'
		// Traefik's API, for Middleware Manager's live view. Its router is in the
		// dynamic file and lets in only the app's private network.
		config.api = {dashboard: false}
		config.entryPoints['traefik-api'] = {address: ':8080'}
		// Plugins installed from Middleware Manager's catalogue are added to the
		// file this start replaced
		let previous
		try {
			previous = yaml.load(fs.readFileSync(previousStatic, 'utf8')).experimental.plugins
		} catch {}
		for (const [name, plugin] of Object.entries(previous ?? {})) {
			if (name === 'badger' || name in PLUGINS || !plugin?.moduleName || !plugin?.version) continue
			config.experimental.plugins[name] = plugin
			log(`keeping the plugin ${name} ${plugin.version} from Middleware Manager`)
		}
	}
	Object.assign(config.experimental.plugins, plugins(settings))
	const everywhere = globalMiddlewares(settings)
	if (everywhere.length > 0) config.entryPoints.websecure.http.middlewares = everywhere
	if (settings.crowdsec.enabled) config.accessLog = ACCESS_LOG
	dump(staticFile, config)

	// Traefik's dynamic configuration. It can hold the OIDC client secret.
	const dynamicFile = path.join(traefikDir, 'dynamic_config.yml')
	const dynamic = load(dynamicFile)
	Object.assign(dynamic.http.middlewares, middlewares(settings))
	if (settings.middlewareManager.enabled) {
		dynamic.http.middlewares['traefik-api-private'] = {ipAllowList: {sourceRange: ['127.0.0.0/8', '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16']}}
		dynamic.http.routers['traefik-api'] = {
			rule: 'PathPrefix(`/api`)',
			service: 'api@internal',
			entryPoints: ['traefik-api'],
			middlewares: ['traefik-api-private'],
		}
	}
	dump(dynamicFile, dynamic, 0o600)

	// Files for the services
	fs.rmSync(secretsDir, {recursive: true, force: true})
	fs.mkdirSync(secretsDir, {recursive: true})
	if (settings.crowdsec.enabled) {
		const key = settings.crowdsec.bouncerKey
		write(keyFile, key, 0o600)
		// CrowdSec registers a bouncer once per name, so a new key gets a new name
		write(path.join(secretsDir, `bouncer_key_traefik-${crypto.createHash('sha256').update(key).digest('hex').slice(0, 8)}`), key, 0o600)
		const acquisition = path.join(dataDir, 'crowdsec/acquis.d')
		write(path.join(acquisition, 'traefik.yaml'), yaml.dump({filenames: ['/var/log/traefik/access.log'], labels: {type: 'traefik'}}))
		if (settings.crowdsec.appsec) {
			write(path.join(acquisition, 'appsec.yaml'), yaml.dump({
				source: 'appsec',
				name: 'traefik',
				listen_addr: '0.0.0.0:7422',
				appsec_configs: ['crowdsecurity/appsec-default'],
				labels: {type: 'appsec'},
			}))
		} else {
			fs.rmSync(path.join(acquisition, 'appsec.yaml'), {force: true})
		}
	} else {
		fs.rmSync(keyFile, {force: true})
	}
	if (settings.middlewareManager.enabled) write(tokenFile, settings.middlewareManager.adminToken, 0o600)
	else fs.rmSync(tokenFile, {force: true})
	if (settings.sablier.enabled) write(groupsFile, JSON.stringify(settings.sablier.groups))
	else fs.rmSync(groupsFile, {force: true})

	// For the app page: whether a restart is needed, and which services run
	write(appliedFile, `${[fingerprint(saved), ...services(settings)].join('\n')}\n`)
	log(`enabled ${active.map((section) => (section === 'geo' ? `${NAMES.geo} (${settings.geo.mode})` : NAMES[section])).join(', ')}`)
	return settings
}

module.exports = {DEFAULTS, NAMES, PLUGINS, GEO_DATABASE, normalize, validate, usable, services, redact, keepSecrets, read, fingerprint, isEnabled, middlewares, globalMiddlewares, plugins, apply}

if (require.main === module) {
	if (process.argv[2] !== 'apply') {
		console.error('Usage: integrations.js apply <previous traefik_config.yml>')
		process.exit(2)
	}
	apply({previousStatic: process.argv[3]})
}
