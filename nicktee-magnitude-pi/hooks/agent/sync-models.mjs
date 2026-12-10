import {mkdir, readFile, rename, writeFile} from 'node:fs/promises'
import {join} from 'node:path'

const directory = process.env.PI_CODING_AGENT_DIR
const baseUrl = process.env.MAGNITUDE_API_URL
async function readJson(file) {
  try { return JSON.parse(await readFile(file, 'utf8')) }
  catch (error) { if (error.code === 'ENOENT') return {}; throw error }
}
async function save(name, update) {
  const file = join(directory, name)
  const current = await readJson(file)
  const next = update(current)
  if (JSON.stringify(next) === JSON.stringify(current)) return
  const temporary = file + '.' + process.pid
  await writeFile(temporary, JSON.stringify(next, null, 2), {mode: 0o600})
  await rename(temporary, file)
}
try {
  const result = await fetch(baseUrl + '/models', {
    headers: {Authorization: 'Bearer ' + process.env.MAGNITUDE_NETWORK_KEY},
    signal: AbortSignal.timeout(5000),
  })
  if (!result.ok) throw new Error('model catalog HTTP ' + result.status)
  const models = (await result.json()).data.map(({id, context_length}) => ({
    id, name: id, contextWindow: context_length || 32768, maxTokens: Math.min(Math.floor((context_length || 32768) / 2), 8192),
  }))
  await mkdir(directory, {recursive: true, mode: 0o700})
  await save('models.json', current => ({...current, providers: {...current.providers, magnitude: {
    api: 'openai-completions', baseUrl, apiKey: '$MAGNITUDE_NETWORK_KEY', models,
  }}}))
  if (models.length) await save('settings.json', current => {
    if (current.defaultProvider && current.defaultProvider !== 'magnitude') return current
    const model = models.find(entry => entry.id === current.defaultModel) || models[0]
    return {...current, defaultProvider: 'magnitude', defaultModel: model.id}
  })
} catch (error) {
  console.error('Magnitude model discovery: ' + error.message)
}
