// Public extension UI + Char wire: answer the original callback exactly once.
import assert from 'node:assert/strict';
import { mkdtemp, readdir, readFile, rm, mkdir, chmod } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { createCharExtension } from './observer.mjs';
const root = await mkdtemp(join(tmpdir(), 'char-pi-feedback-'));
let child; let cleanup;
try {
  const handlers = new Map(); let external;
  const ui = { notify() {}, select(_title, _options, opts) {
    return new Promise(resolve => { external = resolve; opts.signal.addEventListener('abort', () => resolve(undefined), { once: true }); });
  }, confirm(_title, _message, opts) { return this.select('', [], opts).then(v => v === 'Yes'); },
    input(_title, _placeholder, opts) { return this.select('', [], opts); } };
  const ctx = { hasUI: true, ui, cwd: root, sessionManager: { getSessionId: () => 'pi-native-one', getSessionFile: () => join(root, 'session.jsonl') } };
  createCharExtension({ eventsFile: join(root, 'events.jsonl'), feedbackDirectory: join(root, 'feedback') })({ on: (n, f) => handlers.set(n, f) });
  await handlers.get('session_start')({}, ctx);
  cleanup = () => handlers.get('session_shutdown')({}, ctx);
  await handlers.get('agent_start')({}, ctx);
  // Pi can already be waiting when Char starts or is re-enabled.
  let native = ui.select('Choose a color', ['Blue', 'Red']);
  child = spawn('python3', ['-B', resolve('integrations/pi/adapter.py')], { env: { ...process.env, CHAR_WORK_END: 'pi', CHAR_PLUGIN_CONFIG: JSON.stringify({ feedbackDirectory: join(root, 'feedback') }), CHAR_HOOK_EVENTS: join(root, 'events.jsonl') }, stdio: ['pipe', 'pipe', 'pipe'] });
  const frames = []; const pending = new Map(); let errors = '';
  child.stderr.on('data', b => { errors += b; });
  createInterface({ input: child.stdout }).on('line', line => { const f = JSON.parse(line); frames.push(f); if (f.id) pending.get(f.id)?.(f); });
  let sequence = 0;
  async function request(method, params = {}) { const id = String(++sequence); const result = new Promise(r => pending.set(id, r)); child.stdin.write(JSON.stringify({ version: 1, id, method, params })+'\n'); return Promise.race([result, new Promise((_, reject) => setTimeout(() => reject(Error('timeout '+method+' '+errors)), 4000).unref())]); }
  assert((await request('hello')).result.extensions.includes('interaction-v1'));
  const monitorBegan = new Date().toISOString(); await request('start');
  async function feedback() { const deadline = Date.now()+3500; while (Date.now() < deadline) { const f = frames.findLast(f => f.feedback); if (f) return f.feedback; await new Promise(r => setTimeout(r, 20)); } throw Error('No feedback '+errors); }
  async function event(state) { const deadline = Date.now()+3500; while (Date.now() < deadline) { const f = frames.findLast(f => f.event?.state === state); if (f) return f.event; await new Promise(r => setTimeout(r, 20)); } throw Error('No event '+errors); }
  const first = await feedback();
  assert(first.stoppedAt >= monitorBegan, 'current pending snapshot kept its historical timestamp');
  assert.equal(frames.findLast(f => f.event?.state === 'stopped').event.timestamp, first.stoppedAt, 'snapshot occurrence mismatch');
  assert.equal(first.nativeID, 'pi-native-one');
  assert.equal(first.kind, 'questionnaire');
  const identity = { nativeID: first.nativeID, requestID: first.requestID, revision: first.revision };
  assert.equal((await request('feedback.check', identity)).result.valid, true);
  const submission = { ...identity, submissionID: 'submission-blue', answers: { answer: { selected: ['0'] } } };
  assert.equal((await request('feedback.submit', submission)).result.status, 'accepted');
  assert.equal(await native, 'Blue', 'original Pi extension did not receive the answer');
  assert.equal((await request('feedback.submit', submission)).result.status, 'accepted');
  assert.equal((await request('feedback.check', identity)).result.valid, false);
  assert.equal((await request('feedback.submit', { ...submission, submissionID: 'different-answer', answers: { answer: { selected: ['1'] } } })).result.status, 'expired');
  await request('stop'); frames.length = 0;
  await request('start');
  assert.equal((await event('running')).intervention, undefined, 'reconnect replayed a cached user intervention');
  frames.length = 0;
  native = ui.confirm('Allow a harmless check?', 'Run /bin/echo char-pi-check once.');
  const approval = await feedback(); assert.equal(approval.kind, 'approval');
  assert.equal((await request('feedback.submit', { nativeID: approval.nativeID, requestID: approval.requestID, revision: approval.revision, submissionID: 'decline', answers: { answer: { selected: ['no'] } } })).result.status, 'accepted');
  assert.equal(await native, false);
  frames.length = 0;
  native = ui.select('Before monitoring stops', ['Blue','Red']);
  const offlineOld = await feedback();
  await request('stop'); external('Blue'); await native;
  native = ui.select('New prompt while offline', ['Blue','Red']);
  frames.length = 0; const newMonitorBegan = new Date().toISOString(); await request('start');
  const offlineNew = await feedback();
  assert.notEqual(offlineNew.requestID, offlineOld.requestID);
  assert(offlineNew.stoppedAt >= newMonitorBegan, 'new stop inherited the old monitoring generation');
  assert.equal((await request('feedback.submit', {nativeID:offlineNew.nativeID,requestID:offlineNew.requestID,revision:offlineNew.revision,submissionID:'offline-new',answers:{answer:{selected:['1']}}})).result.status,'accepted');
  assert.equal(await native,'Red');
  frames.length = 0;
  native = ui.input('Short reply', 'One sentence');
  const short = await feedback(); assert.equal(short.kind, 'shortReply');
  external('answered in Pi'); assert.equal(await native, 'answered in Pi');
  assert.equal((await request('feedback.submit', { nativeID: short.nativeID, requestID: short.requestID, revision: short.revision, submissionID: 'stale', answers: { answer: { selected: [], text: 'late' } } })).result.status, 'externallyAnswered');
  frames.length = 0;
  await handlers.get('message_end')({message:{role:'assistant',stopReason:'stop'}},ctx);
  await handlers.get('agent_settled')({},ctx);
  const completed = await event('stopped');
  const completedHook = JSON.parse((await readFile(join(root,'events.jsonl'),'utf8')).trim().split('\n').at(-1));
  await request('stop'); frames.length = 0;
  const resumedAt = new Date().toISOString(); await request('start');
  const historical = await event('stopped');
  assert([Date.parse(completed.timestamp),Math.round((completedHook.timestamp+978307200)*1000)].includes(Date.parse(historical.timestamp)), 'reconnect refreshed a historical completed stop');
  assert(Date.parse(historical.timestamp) <= Date.parse(resumedAt));
  assert.equal(historical.intervention, undefined);
  // A dialog left behind by a settled agent must not be remotely answerable,
  // nor may its later native completion rewrite settled state as running.
  await handlers.get('agent_start')({},ctx);frames.length=0;
  native=ui.select('Dialog before agent settles',['Blue','Red']);
  const settling=await feedback();
  await handlers.get('message_end')({message:{role:'assistant',stopReason:'stop'}},ctx);
  await handlers.get('agent_settled')({},ctx);
  assert.equal((await request('feedback.check',{nativeID:settling.nativeID,requestID:settling.requestID,revision:settling.revision})).result.valid,false);
  assert.equal((await request('feedback.submit',{nativeID:settling.nativeID,requestID:settling.requestID,revision:settling.revision,submissionID:'settled-answer',answers:{answer:{selected:['0']}}})).result.status,'expired');
  frames.length=0;external('Red');assert.equal(await native,'Red');
  await request('feedback.check',{nativeID:settling.nativeID,requestID:settling.requestID,revision:settling.revision});
  assert(!frames.some(f=>f.event?.state==='running'),'late native answer revived a settled agent');
  await handlers.get('session_shutdown')({}, ctx);
  cleanup = undefined;
  await request('stop'); child.stdin.end();
  assert.equal(await new Promise(r => child.on('exit', r)), 0, errors); child = null;
  const metadata = await readdir(join(root, 'feedback')); assert.equal(metadata.length, 0);
  assert(!(await readFile(join(root, 'events.jsonl'), 'utf8')).includes('Choose a color'));
  const socketDirectory = `/tmp/char-pi-${process.getuid()}`;
  const before = await readdir(socketDirectory);
  const blocked = join(root, 'read-only'); await mkdir(blocked, { mode: 0o500 });
  const failed = new Map();
  createCharExtension({ eventsFile: join(root, 'events.jsonl'), feedbackDirectory: blocked })({ on: (n, f) => failed.set(n, f) });
  const originalSelect = ui.select;
  await failed.get('session_start')({}, ctx);
  assert.equal(ui.select, originalSelect);
  assert.deepEqual(await readdir(socketDirectory), before, 'failed initialization leaked socket');
  await chmod(blocked, 0o700);
  console.log('Pi original UI callbacks: selection, approval, short reply, external answer, idempotency, cleanup and privacy passed');
} finally { child?.kill(); await cleanup?.(); await rm(root, { recursive: true, force: true }); }
