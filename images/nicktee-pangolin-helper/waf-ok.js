// Answers 200 to everything. ModSecurity proxies each request it approves to
// this server, and the Traefik plugin then sends the original to the resource.
const http = require('node:http')

http.createServer((request, response) => {
	request.resume()
	request.on('end', () => response.writeHead(200).end())
}).listen(8080, '0.0.0.0')
process.on('SIGTERM', () => process.exit(0))
