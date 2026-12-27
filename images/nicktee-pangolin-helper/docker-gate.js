// The only part of the app that can reach Docker, and only when Sablier is
// enabled. It offers Sablier the few Docker API calls it needs, for the
// containers listed on the app page and no others:
//
//   list, inspect and follow the events of listed containers
//   start and stop listed containers, and wait for them to stop
//
// Everything else is refused. Environment variables and commands, which often
// hold passwords, are removed from what Sablier sees. Containers get Sablier's
// labels here, because the compose files of Umbrel apps can't be given any.
const fs = require('node:fs')
const http = require('node:http')

const SOCKET = process.env.DOCKER_SOCKET || '/var/run/docker.sock'
const GROUPS_FILE = process.env.GROUPS_FILE || '/groups/groups.json'

const groupOf = new Map()
for (const group of JSON.parse(fs.readFileSync(GROUPS_FILE, 'utf8'))) {
	for (const name of group.containers) groupOf.set(name, group.name)
}

function docker(method, path) {
	return new Promise((resolve, reject) => {
		const request = http.request({socketPath: SOCKET, method, path}, (response) => {
			const chunks = []
			response.on('data', (chunk) => chunks.push(chunk))
			response.on('end', () => resolve({status: response.statusCode, headers: response.headers, body: Buffer.concat(chunks).toString('utf8')}))
			response.on('error', reject)
		})
		request.on('error', reject)
		request.end()
	})
}

function labels(existing, name) {
	const kept = Object.fromEntries(Object.entries(existing ?? {}).filter(([key]) => !key.startsWith('sablier.')))
	return {...kept, 'sablier.enable': 'true', 'sablier.group': groupOf.get(name)}
}

function send(response, status, body) {
	response.writeHead(status, {'content-type': 'application/json'})
	response.end(typeof body === 'string' ? body : JSON.stringify(body))
}

// listed <id or name>: the container's listed name, or null. Docker accepts
// names, ids and id prefixes, so the name is always taken from Docker's answer.
async function listed(reference) {
	if (!/^[a-zA-Z0-9][a-zA-Z0-9_.-]*$/.test(reference)) return null
	const {status, body} = await docker('GET', `/containers/${reference}/json`)
	if (status !== 200) return null
	const container = JSON.parse(body)
	const name = container.Name.replace(/^\//, '')
	return groupOf.has(name) ? {name, container} : null
}

async function list(response, query) {
	const {status, body} = await docker('GET', `/containers/json?all=${query.get('all') ? 1 : 0}`)
	if (status !== 200) return send(response, status, body)
	const wanted = []
	for (const container of JSON.parse(body)) {
		const name = (container.Names ?? []).map((entry) => entry.replace(/^\//, '')).find((entry) => groupOf.has(entry))
		if (!name) continue
		wanted.push({...container, Command: '', Labels: labels(container.Labels, name)})
	}
	send(response, 200, wanted)
}

function events(request, response, query) {
	const parameters = new URLSearchParams({filters: JSON.stringify({type: ['container']})})
	for (const key of ['since', 'until']) if (query.get(key)) parameters.set(key, query.get(key))
	const upstream = http.request({socketPath: SOCKET, path: `/events?${parameters}`}, (stream) => {
		response.writeHead(stream.statusCode, {'content-type': 'application/json'})
		response.flushHeaders()
		let pending = ''
		stream.setEncoding('utf8')
		stream.on('data', (chunk) => {
			pending += chunk
			const lines = pending.split('\n')
			pending = lines.pop()
			for (const line of lines) {
				if (!line.trim()) continue
				const event = JSON.parse(line)
				const name = event.Actor?.Attributes?.name
				if (!groupOf.has(name)) continue
				event.Actor.Attributes = {...labels({}, name), name, image: event.Actor.Attributes.image}
				response.write(`${JSON.stringify(event)}\n`)
			}
		})
		stream.on('end', () => response.end())
	})
	upstream.on('error', () => response.destroy())
	response.on('close', () => upstream.destroy())
	upstream.end()
}

async function handle(request, response) {
	const url = new URL(request.url, 'http://docker')
	const path = url.pathname.replace(/^\/v[0-9.]+(?=\/)/, '')
	if (path === '/_ping' && ['GET', 'HEAD'].includes(request.method)) {
		const {status, headers} = await docker('GET', '/_ping')
		response.writeHead(status, Object.fromEntries(['api-version', 'ostype', 'content-type'].filter((key) => headers[key]).map((key) => [key, headers[key]])))
		return response.end(request.method === 'HEAD' ? undefined : 'OK')
	}
	if (request.method === 'GET' && path === '/version') {
		const {status, body} = await docker('GET', '/version')
		return send(response, status, body)
	}
	if (request.method === 'GET' && path === '/containers/json') return list(response, url.searchParams)
	if (request.method === 'GET' && path === '/events') return events(request, response, url.searchParams)

	const match = /^\/containers\/([^/]+)\/(json|start|stop|wait)$/.exec(path)
	if (match && request.method === (match[2] === 'json' ? 'GET' : 'POST')) {
		const found = await listed(match[1])
		if (!found) return send(response, 404, {message: `No such container: ${match[1]}`})
		if (match[2] === 'json') {
			const {container, name} = found
			container.Path = ''
			container.Args = []
			container.Config = {...container.Config, Env: [], Cmd: null, Entrypoint: null, Labels: labels(container.Config.Labels, name)}
			return send(response, 200, container)
		}
		const condition = url.searchParams.get('condition')
		const query = match[2] === 'wait' && ['not-running', 'next-exit', 'removed'].includes(condition) ? `?condition=${condition}` : ''
		const {status, body} = await docker('POST', `/containers/${found.container.Id}/${match[2]}${query}`)
		if (match[2] !== 'wait') console.log(`${match[2]} ${found.name}: ${status}`)
		response.writeHead(status)
		return response.end(body)
	}
	console.log(`Refused ${request.method} ${path}`)
	send(response, 403, {message: 'Not allowed'})
}

http.createServer((request, response) => {
	request.resume()
	handle(request, response).catch((error) => {
		console.error(error.message)
		if (!response.headersSent) send(response, 502, {message: "Docker didn't answer"})
		else response.destroy()
	})
}).listen(2375, '0.0.0.0')
process.on('SIGTERM', () => process.exit(0))
