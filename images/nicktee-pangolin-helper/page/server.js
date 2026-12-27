// The app page for Pangolin on Umbrel. It saves the base domain and the
// certificate settings, which the init container applies at the next start,
// and shows the dashboard address, the one-time setup token while no admin
// account exists, and the certificate authority when the app signs its own
// certificates. It reads Pangolin's database read-only.
//
// It also saves the optional integrations, and passes Middleware Manager's
// interface through so it stays behind Umbrel's sign-in instead of getting a
// port of its own.
const http = require('node:http')
const fs = require('node:fs')
const path = require('node:path')

const Database = require('/app/node_modules/better-sqlite3')
const integrations = require('../integrations.js')

const CONFIG_DIR = '/config'
const SETTINGS_FILE = '/settings/pangolin.conf'
const APPLIED_FILE = path.join(CONFIG_DIR, 'applied.conf')
const INTEGRATIONS_FILE = '/settings/integrations.json'
const SERVICES_FILE = '/settings/integrations.enabled'
const INTEGRATIONS_APPLIED_FILE = path.join(CONFIG_DIR, 'integrations-applied')
const GEO_DATABASE_FILE = path.join('/settings', integrations.GEO_DATABASE)
const MAX_BODY = 64 * 1024
const MAX_DATABASE = 64 * 1024 * 1024
const MANAGER = {host: 'middleware-manager', port: 3456}

const DOMAIN_PATTERN = /^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$/
const EMAIL_PATTERN = /^[A-Za-z0-9._%+-]{1,64}@([A-Za-z0-9-]{1,63}\.)+[A-Za-z]{2,63}$/
const MODES = new Set(['letsencrypt', 'selfsigned'])

function readConf(file) {
	const conf = {baseDomain: '', certificates: '', acmeEmail: ''}
	let text
	try {
		text = fs.readFileSync(file, 'utf8')
	} catch {
		return conf
	}
	for (const line of text.split('\n')) {
		const match = /^(BASE_DOMAIN|CERTIFICATES|ACME_EMAIL)=(.*)$/.exec(line.trim())
		if (!match) continue
		const key = {BASE_DOMAIN: 'baseDomain', CERTIFICATES: 'certificates', ACME_EMAIL: 'acmeEmail'}[match[1]]
		conf[key] = match[2]
	}
	return conf
}

function sameConf(a, b) {
	return a.baseDomain === b.baseDomain && a.certificates === b.certificates && a.acmeEmail === b.acmeEmail
}

function openDatabase() {
	return new Database(path.join(CONFIG_DIR, 'db/db.sqlite'), {readonly: true, fileMustExist: true})
}

// Enabled country and region rules, which are Pangolin's own geo-blocking.
// They belong to a resource or to a policy that resources share.
const GEO_RULES = [
	"select count(*) as count from resourceRules where enabled = 1 and match in ('COUNTRY', 'COUNTRY_IS_NOT', 'REGION')",
	`select count(*) as count from resourcePolicyRules r join resourcePolicies p on p.resourcePolicyId = r.resourcePolicyId
		where r.enabled = 1 and p.applyRules = 1 and r.match in ('COUNTRY', 'COUNTRY_IS_NOT', 'REGION')`,
]
function nativeGeoRules() {
	let count = 0
	try {
		const db = openDatabase()
		try {
			for (const query of GEO_RULES) count += db.prepare(query).get().count
		} finally {
			db.close()
		}
	} catch {
		// Pangolin hasn't created its database yet
	}
	return count
}

function readIntegrations() {
	try {
		return integrations.read(INTEGRATIONS_FILE)
	} catch {
		return integrations.normalize({})
	}
}

// What the last start applied: a fingerprint of the settings, then the services
function appliedIntegrations() {
	try {
		const [fingerprint, ...services] = fs.readFileSync(INTEGRATIONS_APPLIED_FILE, 'utf8').trim().split('\n')
		return {fingerprint, services}
	} catch {
		return {fingerprint: '', services: []}
	}
}

function managerRunning() {
	return appliedIntegrations().services.includes('middleware-manager')
}

function integrationStatus() {
	const saved = readIntegrations()
	const anyEnabled = Object.keys(integrations.DEFAULTS).some((section) => integrations.isEnabled(section, saved))
	const wanted = anyEnabled ? integrations.fingerprint(saved) : ''
	return {
		settings: integrations.redact(saved),
		restartNeeded: wanted !== appliedIntegrations().fingerprint,
		managerRunning: managerRunning(),
		hasGeoDatabase: fs.existsSync(GEO_DATABASE_FILE),
		nativeGeoRules: nativeGeoRules(),
	}
}

function readStatus() {
	const saved = readConf(SETTINGS_FILE)
	const applied = readConf(APPLIED_FILE)
	const configured = Boolean(applied.baseDomain)
	const dashboardUrl = configured ? `https://pangolin.${applied.baseDomain}` : null
	const status = {
		saved,
		applied,
		configured,
		restartNeeded: Boolean(saved.baseDomain) && !sameConf(saved, applied),
		dashboardUrl,
		setupUrl: dashboardUrl && `${dashboardUrl}/auth/initial-setup`,
		hasCa: fs.existsSync(path.join(CONFIG_DIR, 'traefik/certs/ca.crt')),
		ports: {
			https: process.env.HTTPS_PORT,
			wireguard: process.env.WG_PORT,
			wireguardClients: process.env.WG_CLIENTS_PORT,
			bitcoin: process.env.BITCOIN_P2P_PORT,
			lightning: process.env.LIGHTNING_P2P_PORT,
		},
		ready: false,
		adminExists: false,
		setupToken: null,
	}
	try {
		const db = openDatabase()
		try {
			status.adminExists = db.prepare('select count(*) as count from user').get().count > 0
			// The token is only useful once the dashboard is on the real domain
			if (!status.adminExists && configured) {
				const row = db.prepare('select token from setupTokens where used = 0 order by dateCreated desc').get()
				status.setupToken = row ? row.token : null
			}
			status.ready = true
		} finally {
			db.close()
		}
	} catch {
		// Pangolin hasn't created its database yet
	}
	return status
}

function validate(input) {
	if (!input || typeof input !== 'object') return {error: 'Send the settings as a JSON object'}
	const baseDomain = String(input.baseDomain ?? '').trim().toLowerCase().replace(/\.$/, '')
	const certificates = String(input.certificates ?? '')
	const acmeEmail = String(input.acmeEmail ?? '').trim()
	if (baseDomain.length > 200 || !DOMAIN_PATTERN.test(baseDomain)) {
		return {error: 'Enter a domain name such as example.com, without https:// or a path'}
	}
	if (baseDomain.startsWith('pangolin.')) {
		return {error: 'Enter the base domain without "pangolin.": the dashboard becomes pangolin.<base domain>'}
	}
	if (!MODES.has(certificates)) return {error: 'Choose how certificates are made'}
	if (certificates === 'letsencrypt' && !EMAIL_PATTERN.test(acmeEmail)) {
		return {error: "Let's Encrypt needs an email address for expiry notices"}
	}
	return {settings: {baseDomain, certificates, acmeEmail: certificates === 'letsencrypt' ? acmeEmail : ''}}
}

function saveSettings(settings) {
	writeFile(SETTINGS_FILE, `BASE_DOMAIN=${settings.baseDomain}\nCERTIFICATES=${settings.certificates}\nACME_EMAIL=${settings.acmeEmail}\n`)
}

function send(response, code, body, type = 'application/json') {
	response.writeHead(code, {
		'content-type': type,
		'cache-control': 'no-store',
		'x-content-type-options': 'nosniff',
		'x-frame-options': 'SAMEORIGIN',
	})
	response.end(type === 'application/json' ? JSON.stringify(body) : body)
}

function writeFile(file, text) {
	fs.writeFileSync(`${file}.tmp`, text, {mode: 0o600})
	fs.renameSync(`${file}.tmp`, file)
}

function saveIntegrations(input) {
	const settings = integrations.keepSecrets(integrations.normalize(input), readIntegrations())
	const error = integrations.validate(settings)
	if (error) return error
	if (settings.geo.mode === 'native' && !fs.existsSync(GEO_DATABASE_FILE)) {
		return "Geo-blocking: upload a GeoLite2 Country database before choosing Pangolin's own rules"
	}
	if (settings.geo.mode === 'plugin') {
		const rules = nativeGeoRules()
		if (rules > 0) {
			return `Geo-blocking: ${rules} of Pangolin's own country rules are still enabled. Remove them in the Pangolin dashboard before choosing the GeoBlock plugin, or visitors are checked twice`
		}
	}
	writeFile(INTEGRATIONS_FILE, `${JSON.stringify(settings, null, 2)}\n`)
	// Read by exports.sh, which can't parse JSON
	writeFile(SERVICES_FILE, `${integrations.services(settings).join('\n')}\n`)
	return null
}

// A custom header can't be sent by another site's form, and a script on
// another origin would need a CORS preflight this server never answers, so
// only this page can change anything
function fromThisPage(request, type) {
	return request.headers['x-pangolin-settings'] === '1' && type.test(request.headers['content-type'] || '')
}

function handleIntegrations(request, response) {
	if (!fromThisPage(request, /^application\/json\b/)) return send(response, 403, {error: 'Missing request header'})
	readBody(request, response, MAX_BODY, (body) => {
		let input
		try {
			input = JSON.parse(body.toString('utf8'))
		} catch {
			return send(response, 400, {error: 'The request is not valid JSON'})
		}
		let error
		try {
			error = saveIntegrations(input)
		} catch {
			return send(response, 500, {error: "Couldn't write the settings to the app's data folder"})
		}
		if (error) return send(response, 400, {error})
		send(response, 200, integrationStatus())
	})
}

function handleGeoDatabase(request, response) {
	if (!fromThisPage(request, /^application\/octet-stream\b/)) return send(response, 403, {error: 'Missing request header'})
	readBody(request, response, MAX_DATABASE, (body) => {
		// The metadata at the end of a MaxMind database starts with this marker
		// and names the database type
		const marker = body.lastIndexOf(Buffer.from('\xab\xcd\xefMaxMind.com', 'latin1'))
		if (marker < 0 || !/Country/.test(body.subarray(marker).toString('latin1'))) {
			return send(response, 400, {error: "This isn't a MaxMind country database. Choose the GeoLite2-Country.mmdb file from the extracted download"})
		}
		try {
			writeFile(GEO_DATABASE_FILE, body)
		} catch {
			return send(response, 500, {error: "Couldn't write the database to the app's data folder"})
		}
		send(response, 200, integrationStatus())
	})
}

// Everything this page doesn't serve itself belongs to Middleware Manager,
// whose interface expects to be at the root of its address. It asks for its own
// admin token on top of Umbrel's sign-in.
function passToManager(request, response) {
	const upstream = http.request({...MANAGER, method: request.method, path: request.url, headers: request.headers}, (answer) => {
		response.writeHead(answer.statusCode, answer.headers)
		answer.pipe(response)
	})
	upstream.on('error', () => {
		if (response.headersSent) return response.destroy()
		send(response, 502, "Middleware Manager isn't answering yet. Try again in a moment.", 'text/plain; charset=utf-8')
	})
	response.on('close', () => upstream.destroy())
	request.pipe(upstream)
}

function readBody(request, response, limit, done) {
	let size = 0
	const chunks = []
	request.on('data', (chunk) => {
		size += chunk.length
		if (size > limit) {
			send(response, 413, {error: 'Request too large'})
			request.destroy()
		} else {
			chunks.push(chunk)
		}
	})
	request.on('end', () => {
		if (!response.writableEnded) done(Buffer.concat(chunks))
	})
}

function handleSave(request, response) {
	if (!fromThisPage(request, /^application\/json\b/)) return send(response, 403, {error: 'Missing request header'})
	readBody(request, response, MAX_BODY, (body) => {
		let input
		try {
			input = JSON.parse(body.toString('utf8'))
		} catch {
			return send(response, 400, {error: 'The request is not valid JSON'})
		}
		const {settings, error} = validate(input)
		if (error) return send(response, 400, {error})
		try {
			saveSettings(settings)
		} catch {
			return send(response, 500, {error: "Couldn't write the settings to the app's data folder"})
		}
		send(response, 200, readStatus())
	})
}

const server = http.createServer((request, response) => {
	const pathname = request.url.split('?')[0]
	if (pathname === '/umbrel/settings' && request.method === 'POST') {
		handleSave(request, response)
	} else if (pathname === '/umbrel/integrations' && request.method === 'POST') {
		handleIntegrations(request, response)
	} else if (pathname === '/umbrel/geo-database' && request.method === 'POST') {
		handleGeoDatabase(request, response)
	} else if (pathname !== '/' && !pathname.startsWith('/umbrel/') && managerRunning()) {
		passToManager(request, response)
	} else if (request.method !== 'GET') {
		send(response, 405, {error: 'Method not allowed'})
	} else if (pathname === '/') {
		send(response, 200, fs.readFileSync(path.join(__dirname, 'index.html')), 'text/html; charset=utf-8')
	} else if (pathname === '/umbrel/icon.svg') {
		send(response, 200, fs.readFileSync(path.join(__dirname, 'icon.svg')), 'image/svg+xml')
	} else if (pathname === '/umbrel/status') {
		send(response, 200, readStatus())
	} else if (pathname === '/umbrel/integrations') {
		send(response, 200, integrationStatus())
	} else if (pathname === '/umbrel/ca.crt') {
		try {
			const certificate = fs.readFileSync(path.join(CONFIG_DIR, 'traefik/certs/ca.crt'))
			response.writeHead(200, {
				'content-type': 'application/x-pem-file',
				'content-disposition': 'attachment; filename="pangolin-umbrel-ca.crt"',
			})
			response.end(certificate)
		} catch {
			send(response, 404, 'The certificate authority has not been created yet', 'text/plain')
		}
	} else {
		send(response, 404, 'Not found', 'text/plain')
	}
})

server.listen(8080, '0.0.0.0')
process.on('SIGTERM', () => process.exit(0))
