// The pretend laptop for filming one held alert on the runner (ios-sim-test.yml, input clip). It sits in front of the
// fake laptop's page server and answers only /api/omahome/next itself, in the shape CONTRACT.md gives app 1.2.
// Everything is invented: the player, the whisper. POST /say (control port) brings the whisper after `wait` ms.
import http from 'node:http'
const [PORT, UP, CTL] = [47880, 47882, 47883], said = [], waiting = new Set()
const whisper = () => ({ id: Date.now(), kind: 'whisper', title: 'Gorrim Vane whispers', body: 'you around for a dungeon?', path: 'omahome://chat/whisper/Gorrim%20Vane', name: 'Gorrim Vane', cls: 'WARRIOR', reply: true,
  held: { look: 'whisper', panel: { name: 'Gorrim Vane', tag: 'Whisper', col: '#ff80ff', line: 'you around for a dungeon?', pic: '/book/icons/classicon_warrior.jpg' },
    asks: { sec: { to: 'whisper', name: 'Gorrim Vane', text: 'one sec' }, invite: { act: 'invite', name: 'Gorrim Vane' }, reply: { to: 'whisper', name: 'Gorrim Vane', text: '' } } } })
// the quiet card (sheet 140): POST /say?place=... on the control port moves him there. Off until a place is set
let place = ''
const card = () => place ? { title: 'Tavi Ember · Level 31', body: `Thousand Needles, ${place}`, rev: 'r' + place, held: { look: 'card', panel: { name: 'Tavi Ember', tag: 'Paladin', col: '#f48cba', line: place, pic: '/book/icons/classicon_paladin.jpg' },
  asks: Object.fromEntries(['wave', 'salute', 'bow', 'laugh', 'reload'].map(act => [act, { act }])) } } : null
const first = Date.now()
const answer = after => ({ last: said.at(-1)?.id ?? first, wow: true, alerts: after ? said.filter(a => a.id > after) : [], card: card() })
const json = (res, v) => res.writeHead(200, { 'Content-Type': 'application/json' }).end(JSON.stringify(v))
http.createServer((req, res) => {
  const u = new URL(req.url, 'http://x')
  if (u.pathname === '/api/omahome/next') {
    const after = Number(u.searchParams.get('after')), a = answer(after)
    console.log(new Date().toISOString(), 'next', after, a.alerts.length)
    if (!after || a.alerts.length || (u.searchParams.get('card') ?? '') !== (a.card?.rev ?? '')) return json(res, a)
    const go = () => { waiting.delete(go); clearTimeout(t); json(res, answer(after)) }, t = setTimeout(go, 25_000)
    waiting.add(go); res.on('close', () => { waiting.delete(go); clearTimeout(t) }); return
  }
  // the card test doesn't need the remote: its moving campfire starved the runner (no GPU), so the app gets a still page
  if (process.env.PLAIN && req.method === 'GET' && (u.pathname === '/' || u.pathname.startsWith('/pair/'))) return res.writeHead(200, { 'Content-Type': 'text/html' }).end('<body style="background:#04060a;color:#f0e2bf;font:20px system-ui;padding:120px 40px">plain page')
  const log = u.pathname === '/api/send' || u.pathname.startsWith('/book/icons/classicon')
  const up = http.request({ host: '127.0.0.1', port: UP, path: req.url, method: req.method, headers: req.headers }, r => { if (log) console.log(new Date().toISOString(), req.method, u.pathname, r.statusCode); res.writeHead(r.statusCode, r.headers); r.pipe(res) })
  up.on('error', () => res.writeHead(502).end())
  if (u.pathname === '/api/send') req.on('data', d => console.log('sent', String(d)))
  req.pipe(up)
}).listen(PORT, '127.0.0.1')
http.createServer((req, res) => {
  const q = new URL(req.url, 'http://x').searchParams, wait = Number(q.get('wait') ?? 0)
  if (q.has('place')) { place = q.get('place'); console.log(new Date().toISOString(), 'moved to', place, 'waiting:', waiting.size); for (const go of [...waiting]) go(); return json(res, { ok: true }) }
  setTimeout(() => { said.push(whisper()); console.log(new Date().toISOString(), 'whisper, waiting:', waiting.size); for (const go of [...waiting]) go() }, wait); json(res, { ok: true })
}).listen(CTL, '127.0.0.1')
