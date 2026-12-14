// Probe 2: thread/start + turn/start, print deltas, auto-decline approvals.
// Usage: node tools/ws-turn-probe.mjs ws://127.0.0.1:4577 <token>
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
function reply(rid, result) {
  ws.send(JSON.stringify({ jsonrpc: '2.0', id: rid, result }));
}
ws.on('message', (data) => {
  const msg = JSON.parse(data.toString());
  if (msg.id && pending.has(msg.id)) {
    const p = pending.get(msg.id); pending.delete(msg.id);
    if (msg.error) p.rej(new Error(JSON.stringify(msg.error))); else p.res(msg.result);
    return;
  }
  if (msg.method && msg.id) { // server -> client request (approval etc.)
    console.log('SERVER REQUEST:', msg.method, JSON.stringify(msg.params).slice(0, 300));
    reply(msg.id, { decision: 'decline' });
    return;
  }
  if (msg.method === 'item/agentMessage/delta') process.stdout.write(msg.params.delta);
  else if (msg.method === 'turn/completed') { console.log('\nTURN COMPLETED'); ws.close(); process.exit(0); }
  else if (msg.method === 'error') console.log('ERROR NOTIF:', JSON.stringify(msg.params).slice(0, 400));
});
ws.on('open', async () => {
  try {
    await send('initialize', {
      clientInfo: { name: 'ai-locman-mobile-probe', title: 'AI Locman Mobile Probe', version: '0.1.0' },
      capabilities: { experimentalApi: true },
    });
    const th = await send('thread/start', {
      cwd: '/root/ai-locman-mobile',
      approvalPolicy: 'on-request',
      approvalsReviewer: 'user',
      ephemeral: true,
    });
    console.log('THREAD:', th.thread?.id, 'approvalPolicy:', JSON.stringify(th.approvalPolicy), 'reviewer:', th.approvalsReviewer);
    console.log('sandbox/reviewer fields:', JSON.stringify({ sandbox: th.sandbox, activePermissionProfile: th.activePermissionProfile }).slice(0, 300));
    await send('turn/start', {
      threadId: th.thread.id,
      input: [{ type: 'text', text: 'Ответь одним словом: OK. Больше ничего не делай, команды не запускай.' }],
    });
    console.log('TURN STARTED');
  } catch (e) { console.error('ERR', e.message); process.exit(1); }
});
ws.on('error', (e) => { console.error('WS ERR', e.message); process.exit(2); });
setTimeout(() => { console.error('\nTIMEOUT'); process.exit(3); }, 180000);
