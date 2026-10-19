// Real installed Pi CLI, local model fixture, original extension UI promises.
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { spawn, execFileSync } from 'node:child_process';
import { createInterface } from 'node:readline';
const [piBinary, hookBinary] = process.argv.slice(2);
assert(piBinary && hookBinary, 'Provide installed pi and char-hook');
const root = await mkdtemp(join(tmpdir(), 'char-pi-native-feedback-')); const children = [];
const receipts = [];
const server = createServer(async (req, res) => {
  let body = ''; for await (const data of req) body += data;
  const input = JSON.parse(body); const tool = input.messages.findLast(m => m.role === 'tool');
  res.writeHead(200, { 'Content-Type': 'text/event-stream' });
  const chunk = (delta, finish_reason = null) => ({ id: 'fixture', object: 'chat.completion.chunk', created: 1, model: 'fixture', choices: [{ index: 0, delta, finish_reason }] });
  if (tool) {
    receipts.push(tool.content); res.write('data: '+JSON.stringify(chunk({ role: 'assistant', content: 'Native callback received' }))+'\n\n');
    res.write('data: '+JSON.stringify(chunk({}, 'stop'))+'\n\n');
  } else {
    res.write('data: '+JSON.stringify(chunk({ role: 'assistant', tool_calls: [{ index: 0, id: 'probe', type: 'function', function: { name: 'char_probe', arguments: '{}' } }] }))+'\n\n');
    res.write('data: '+JSON.stringify(chunk({}, 'tool_calls'))+'\n\n');
  }
  res.end('data: [DONE]\n\n');
});
await new Promise(r => server.listen(0, '127.0.0.1', r));
function wire(child) {
  let sequence = 0; const frames = []; const pending = new Map(); let error = '';
  child.stderr.on('data', b => { error += b; });
  createInterface({ input: child.stdout }).on('line', line => { const f = JSON.parse(line); frames.push(f); pending.get(f.id)?.(f); });
  async function wait(predicate, timeout = 8000) { const until = Date.now()+timeout; while (Date.now() < until) { const index = frames.findIndex(predicate); if (index >= 0) return frames.splice(index, 1)[0]; await new Promise(r => setTimeout(r, 10)); } throw Error('Native timeout '+error+' '+JSON.stringify(frames.slice(-8)));  }
  async function request(method, params = {}) { const id = 'r'+(++sequence); child.stdin.write(JSON.stringify({ version: 1, id, method, params })+'\n'); return wait(f => f.id === id); }
  return { request, wait };
}
try {
  const agent = join(root, 'agent'); const extension = join(root, 'extension'); await mkdir(agent);
  await writeFile(join(agent, 'models.json'), JSON.stringify({ providers: { 'char-local': { baseUrl: `http://127.0.0.1:${server.address().port}/v1`, api: 'openai-completions', apiKey: 'fixture', models: [{ id: 'fixture', name: 'Fixture', reasoning: false, input: ['text'], contextWindow: 16384, maxTokens: 1000, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } }] } } }));
  await writeFile(join(agent, 'settings.json'), JSON.stringify({ retry: { enabled: false }, cacheWarming: { enabled: false } }));
  const events = join(root, 'events.jsonl'); const feedback = join(root, 'feedback');
  execFileSync('python3', [resolve('integrations/pi/install.py'), '--extension-dir', extension, '--hook-binary', resolve(hookBinary), '--events-file', events, '--feedback-directory', feedback]);
  await writeFile(join(root, 'probe.mjs'), `export default pi => pi.registerTool({name:'char_probe',label:'Char probe',description:'Ask harmless UI questions',parameters:{type:'object',properties:{}},async execute(id,args,signal,update,ctx){const color=await ctx.ui.select('Choose a color',['Blue','Red'],{signal});const note=await ctx.ui.input('Short reply','One sentence',{signal});const allow=await ctx.ui.confirm('Allow harmless probe?','This test performs no commands or file writes.',{signal});return {content:[{type:'text',text:JSON.stringify({color,note,allow})}],details:{}};}});`);
  const pi = spawn(resolve(piBinary), ['--offline', '--mode', 'rpc', '--no-extensions', '--no-skills', '--no-prompt-templates', '--no-themes', '--no-context-files', '--no-approve', '--tools', 'char_probe', '--no-session', '--extension', join(extension, 'index.ts'), '--extension', join(root, 'probe.mjs'), '--provider', 'char-local', '--model', 'fixture'], { cwd: root, env: { PATH: process.env.PATH, HOME: root, PI_CODING_AGENT_DIR: agent, PI_OFFLINE: '1' }, stdio: ['pipe', 'pipe', 'pipe'] }); children.push(pi);
  const native = wire(pi);
  const adapter = spawn('python3', ['-B', resolve('integrations/pi/packages/pi.charintegration/adapter.py')], { env: { ...process.env, CHAR_HOOK_EVENTS: events, CHAR_PLUGIN_CONFIG: JSON.stringify({ feedbackDirectory: feedback, extensionDirectory: extension }) }, stdio: ['pipe', 'pipe', 'pipe'] }); children.push(adapter);
  const char = wire(adapter); assert.equal((await char.request('inspect')).result.status, 'ready'); await char.request('start');
  pi.stdin.write(JSON.stringify({ id: 'prompt', type: 'prompt', message: 'Call char_probe once, then finish.' })+'\n');
  for (const [kind, answer] of [['questionnaire', { selected: ['0'] }], ['shortReply', { selected: [], text: 'extra detail from Char' }], ['approval', { selected: ['no'] }]]) {
    let f; try { f = (await char.wait(f => f.feedback)).feedback; } catch (e) { await native.wait(() => false, 1); throw e; } assert.equal(f.kind, kind);
    const identity = Object.fromEntries(['nativeID', 'requestID', 'revision'].map(k => [k, f[k]]));
    const reply = await char.request('feedback.submit', { ...identity, submissionID: 'native-'+kind, answers: { answer } });
    assert.equal(reply.result.status, 'accepted');
  }
  await native.wait(f => f.type === 'agent_settled');
  const received = receipts.map(v => typeof v === 'string' ? v : JSON.stringify(v)).join('\n');
  assert(received.includes('Blue') && received.includes('extra detail from Char') && received.includes('"allow":false'), received);
  await char.request('stop'); adapter.stdin.end(); assert.equal(await new Promise(r => adapter.once('exit', r)), 0);
  pi.kill('SIGTERM'); await new Promise(r => pi.once('exit', r)); children.length = 0;
  console.log('Installed Pi CLI: three sequential native UI promises received Char choice, custom text and approval denial; original tool result reached local model fixture');
} finally {
  for (const child of children) child.kill('SIGTERM');
  await new Promise(r => server.close(r)); await rm(root, { recursive: true, force: true });
}
