// Keeps Traefik's access log, which is written for CrowdSec, from growing
// without limit. Copies it to access.log.1 and empties it in place, so neither
// Traefik nor CrowdSec has to reopen it. The copy's name keeps it out of
// CrowdSec's acquisition.
const fs = require('node:fs')

const LOG = '/var/log/traefik/access.log'
const MAX_BYTES = Number(process.env.MAX_BYTES || 50 * 1024 * 1024)
const INTERVAL = Number(process.env.INTERVAL_SECONDS || 300) * 1000

function rotate() {
	try {
		if (fs.statSync(LOG).size < MAX_BYTES) return
		fs.copyFileSync(LOG, `${LOG}.1`)
		fs.truncateSync(LOG, 0)
		console.log('Rotated the access log')
	} catch (error) {
		if (error.code !== 'ENOENT') console.error(`Couldn't rotate the access log: ${error.message}`)
	}
}

rotate()
setInterval(rotate, INTERVAL)
process.on('SIGTERM', () => process.exit(0))
