// The fake laptop's test-only door (omashu-dev.ts DEV_CONTROL on the runner): POST /set with BODY.
var r = http.post((typeof CONTROL !== 'undefined' ? CONTROL : 'http://127.0.0.1:47881') + '/set', { body: BODY, headers: { 'Content-Type': 'application/json' } });
output.set = r.body;
