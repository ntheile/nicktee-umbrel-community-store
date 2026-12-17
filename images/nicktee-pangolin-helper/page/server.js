// The app page for Pangolin on Umbrel. It saves the base domain and the
// certificate settings, which the init container applies at the next start,
// and shows the dashboard address, the one-time setup token while no admin
// account exists, and the certificate authority when the app signs its own
// certificates. It reads Pangolin's database read-only.
const http = require('node:http')
const fs = require('node:fs')
const path = require('node:path')

const Database = require('/app/node_modules/better-sqlite3')

const CONFIG_DIR = '/config'
const SETTINGS_FILE = '/settings/pangolin.conf'
const APPLIED_FILE = path.join(CONFIG_DIR, 'applied.conf')
const MAX_BODY = 4096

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
		const db = new Database(path.join(CONFIG_DIR, 'db/db.sqlite'), {readonly: true, fileMustExist: true})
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
	const text = `BASE_DOMAIN=${settings.baseDomain}\nCERTIFICATES=${settings.certificates}\nACME_EMAIL=${settings.acmeEmail}\n`
	fs.writeFileSync(`${SETTINGS_FILE}.tmp`, text, {mode: 0o600})
	fs.renameSync(`${SETTINGS_FILE}.tmp`, SETTINGS_FILE)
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

function handleSave(request, response) {
	// A custom header and a JSON body can't be sent by another site's form, and
	// a script on another origin would need a CORS preflight this server never
	// answers, so only this page can change the settings
	if (request.headers['x-pangolin-settings'] !== '1' || !/^application\/json\b/.test(request.headers['content-type'] || '')) {
		return send(response, 403, {error: 'Missing request header'})
	}
	let size = 0
	const chunks = []
	request.on('data', (chunk) => {
		size += chunk.length
		if (size > MAX_BODY) {
			send(response, 413, {error: 'Request too large'})
			request.destroy()
		} else {
			chunks.push(chunk)
		}
	})
	request.on('end', () => {
		if (response.writableEnded) return
		let input
		try {
			input = JSON.parse(Buffer.concat(chunks).toString('utf8'))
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
	const {pathname} = new URL(request.url, 'http://localhost')
	if (pathname === '/api/settings' && request.method === 'POST') {
		handleSave(request, response)
	} else if (request.method !== 'GET') {
		send(response, 405, {error: 'Method not allowed'})
	} else if (pathname === '/') {
		send(response, 200, fs.readFileSync(path.join(__dirname, 'index.html')), 'text/html; charset=utf-8')
	} else if (pathname === '/icon.svg') {
		send(response, 200, fs.readFileSync(path.join(__dirname, 'icon.svg')), 'image/svg+xml')
	} else if (pathname === '/api/status') {
		send(response, 200, readStatus())
	} else if (pathname === '/ca.crt') {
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
