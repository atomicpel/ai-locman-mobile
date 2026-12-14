// Probe: connects to codex app-server WS, initialize + thread/list.
// Usage: node tools/ws-probe.mjs ws://127.0.0.1:4577 <token>
import { createRequire } from 'node:module';
const require = createRequire('/root/ECC/node_modules/');
const WebSocket = require('ws');

const url = process.argv[2];
const token = process.argv[3];
const ws = new WebSocket(url, { headers: { Authorization: `Bearer ${token}` } });
let id = 0;
const pending = new Map();
function send(method, params) {
  const mid = ++id;
  ws.send(JSON.stringify({ jsonrpc: '2.0', id: mid, method, params }));
  return new Promise((res, rej) => pending.set(mid, { res, rej }));
}
ws.on('message', (data) => {
  const msg = JSON.parse(data.toString());
  if (msg.id && pending.has(msg.id)) {
    const p = pending.get(msg.id);
    pending.delete(msg.id);
    if (msg.error) p.rej(new Error(JSON.stringify(msg.error)));
    else p.res(msg.result);
  } else {
    console.log('NOTIF/REQ:', JSON.stringify(msg).slice(0, 400));
  }
});
ws.on('open', async () => {
  try {
    const init = await send('initialize', {
      clientInfo: { name: 'ai-locman-mobile-probe', title: 'AI Locman Mobile Probe', version: '0.1.0' },
      capabilities: { experimentalApi: true },
    });
    console.log('INIT OK:', JSON.stringify(init).slice(0, 300));
    const threads = await send('thread/list', { limit: 3 });
    console.log('THREADS:', JSON.stringify(threads).slice(0, 800));
    ws.close();
    process.exit(0);
  } catch (e) {
    console.error('ERR', e.message);
    process.exit(1);
  }
});
ws.on('error', (e) => { console.error('WS ERR', e.message); process.exit(2); });
setTimeout(() => { console.error('TIMEOUT'); process.exit(3); }, 20000);
