// The pretend laptop for filming one held alert on the runner (ios-sim-test.yml, input clip). It sits in front of the
// fake laptop's page server and answers only /api/omahome/next itself, in the shape CONTRACT.md gives app 1.2.
// Everything is invented: the player, the whisper. POST /say (control port) brings the whisper after `wait` ms.
import http from 'node:http'
const [PORT, UP, CTL] = [47880, 47882, 47883], said = [], waiting = new Set()
const whisper = () => ({ id: Date.now(), kind: 'whisper', title: 'Gorrim Vane whispers', body: 'you around for a dungeon?', path: 'omahome://chat/whisper/Gorrim%20Vane', name: 'Gorrim Vane', cls: 'WARRIOR', reply: true,
  held: { look: 'whisper', panel: { name: 'Gorrim Vane', tag: 'Whisper', col: '#ff80ff', line: 'you around for a dungeon?', pic: '/book/icons/classicon_warrior.jpg' },
    asks: { sec: { to: 'whisper', name: 'Gorrim Vane', text: 'one sec' }, invite: { act: 'invite', name: 'Gorrim Vane' }, reply: { to: 'whisper', name: 'Gorrim Vane', text: '' } } } })
const first = Date.now()
const answer = after => ({ last: said.at(-1)?.id ?? first, wow: true, alerts: after ? said.filter(a => a.id > after) : [], card: null })
const json = (res, v) => res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(v))
http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x')
  if (u.pathname === '/api/omahome/next') {
    const after = Number(u.searchParams.get('after')), a = answer(after)
    console.log(new Date().toISOString(), 'next', after, a.alerts.length)
    if (!after || a.alerts.length) return json(res, a)
    const go = () => { waiting.delete(go); clearTimeout(t); json(res, answer(after)) }, t = setTimeout(go, 25_000)
    waiting.add(go); res.on('close', () => { waiting.delete(go); clearTimeout(t) }); return
  }
  const log = u.pathname === '/api/send' || u.pathname.startsWith('/book/icons/classicon')
  const up = http.request({ host: '127.0.0.1', port: UP, path: req.url, method: req.method, headers: req.headers }, r => { if (log) console.log(new Date().toISOString(), req.method, u.pathname, r.statusCode); res.writeHead(r.statusCode, r.headers); r.pipe(res) })
  up.on('error', () => res.writeHead(502).end())
  if (u.pathname === '/api/send') req.on('data', d => console.log('sent', String(d)))
  req.pipe(up)
}).listen(PORT, '127.0.0.1')
http.createServer((req, res) => {
  const wait = Number(new URL(req.url, 'http://x').searchParams.get('wait') ?? 0)
  setTimeout(() => { said.push(whisper()); console.log(new Date().toISOString(), 'whisper, waiting:', waiting.size); for (const go of [...waiting]) go() }, wait); json(res, { ok: true })
}).listen(CTL, '127.0.0.1')
