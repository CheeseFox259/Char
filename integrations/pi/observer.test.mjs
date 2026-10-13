import assert from 'node:assert/strict';
import { mkdtemp, readFile, writeFile, chmod, rm, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { execFileSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';
import { createCharExtension } from './observer.mjs';

const root = await mkdtemp(join(tmpdir(), 'char-pi-'));
const terminalKeys = ['TMUX_PANE', 'TMUX', 'TERM_PROGRAM', 'WARP_FOCUS_URL', 'WARP_TERMINAL_SESSION_UUID'];
const previousTerminal = Object.fromEntries(terminalKeys.map(key => [key, process.env[key]]));
try {
  const capture = join(root, 'capture.py');
  const stream = join(root, 'events.jsonl');
  await writeFile(capture, '#!/usr/bin/env python3\nimport os,sys\nassert sys.argv[1:]==["--pi"]\nwith open(os.environ["CHAR_HOOK_EVENTS"],"a") as f: f.write(sys.stdin.read()+"\\n")\n');
  await chmod(capture, 0o700);
  const extensionDir = join(root, 'extension');
  const installer = resolve('integrations/pi/install.py');
  const args = [installer, '--extension-dir', extensionDir, '--hook-binary', capture, '--events-file', stream];
  execFileSync('python3', args);
  const firstInstall = await readFile(join(extensionDir, 'index.js'), 'utf8');
  execFileSync('python3', args);
  assert.equal(await readFile(join(extensionDir, 'index.js'), 'utf8'), firstInstall);
  assert.equal((await stat(join(extensionDir, 'index.js'))).mode & 0o777, 0o600);
  const installed = (await import(pathToFileURL(join(extensionDir, 'index.js')))).default;
  const handlers = new Map();
  installed({ on: (name, handler) => handlers.set(name, handler) });
  const ctx = { sessionManager: { getSessionId: () => 'native-session', getSessionFile: () => '/private/session.jsonl' } };
  const emit = async (name, extra = {}) => handlers.get(name)?.({ type: name, ...extra }, ctx);
  delete process.env.TMUX_PANE;
  delete process.env.TMUX;
  process.env.TERM_PROGRAM = 'WarpTerminal';
  process.env.WARP_TERMINAL_SESSION_UUID = 'c7598b11de4d4560877a5e3881619aaa';
  process.env.WARP_FOCUS_URL = 'warposs://session/c7598b11de4d4560877a5e3881619aaa';
  await emit('ui_prompt_start', { title: 'PRIVATE UI TEXT' }); // Idle prompts are not agent stops.
  await emit('agent_start');
  await emit('message_end', { message: { role: 'assistant', stopReason: 'error', errorMessage: 'PRIVATE ERROR', content: 'PRIVATE OUTPUT' } });
  assert.equal((await readFile(stream, 'utf8')).trim().split('\n').length, 1, 'transient error created a stop');
  await emit('message_end', { message: { role: 'assistant', stopReason: 'stop' } }); // Retry recovered.
  await emit('ui_prompt_start', { kind: 'confirm', title: 'PRIVATE CONFIRMATION' });
  await emit('ui_prompt_end', { kind: 'confirm' });
  await emit('agent_settled');
  process.env.TMUX_PANE = '%2';
  process.env.TMUX = '/private/tmux-501/default,123,0';
  await emit('agent_start');
  await emit('message_end', { message: { role: 'assistant', stopReason: 'error' } });
  await emit('agent_settled');
  await emit('agent_start');
  await emit('message_end', { message: { role: 'assistant', stopReason: 'aborted' } });
  await emit('agent_settled');
  await emit('session_shutdown', { reason: 'quit' });
  const content = await readFile(stream, 'utf8');
  const records = content.trim().split('\n').map(JSON.parse);
  assert.deepEqual(records.map(r => Object.keys(r.state)[0] === 'stopped' ? 'settled' : Object.keys(r.state)[0]), ['running', 'settled', 'running', 'settled', 'running', 'settled', 'running', 'settled', 'closed']);
  assert.equal(records[1].state.stopped._0, 'question');
  assert.equal(records[3].state.stopped._0, 'turnEnded');
  assert.equal(records[5].state.stopped._0, 'failure');
  assert.equal(records[7].state.stopped._0, 'unclassified');
  assert.equal(records[0].target.tmuxPaneID, undefined);
  assert.equal(records[0].target.bundleIdentifier, 'dev.warp.WarpOss');
  assert.equal(records[0].target.terminalSessionUUID, 'c7598b11de4d4560877a5e3881619aaa');
  assert.equal(records[0].target.terminalIdentityObserved, true);
  assert.equal(records[4].target.terminalSessionUUID, undefined, 'tmux inherited UUID must not claim a direct Warp identity');
  assert.equal(records[4].target.tmuxPaneID, '%2');
  assert(!content.includes('PRIVATE'), 'private event bodies persisted');
  assert(records.every(r => r.key.nativeID === 'native-session' && r.target.processID === process.pid));

  // A removed development bundle must not write outside Pi's TUI renderer.
  // Exercise the real filesystem failure, including shutdown and print mode.
  const failures = new Map();
  const notices = [];
  createCharExtension({ hookBinary: join(root, 'removed-build', 'char-hook'), eventsFile: '/dev/null/events' })({
    on: (name, handler) => failures.set(name, handler),
  });
  const uiContext = { ...ctx, hasUI: true, ui: { notify: (...args) => notices.push(args) } };
  const stderrWrite = process.stderr.write;
  const stdoutWrite = process.stdout.write;
  let terminalOutput = '';
  process.stderr.write = process.stdout.write = text => { terminalOutput += text; return true; };
  try {
    await failures.get('agent_start')({}, uiContext);
    await failures.get('agent_settled')({}, uiContext);
    await failures.get('session_shutdown')({}, uiContext);
    const headless = new Map();
    createCharExtension({ hookBinary: join(root, 'missing-hook'), eventsFile: '/dev/null/events' })({
      on: (name, handler) => headless.set(name, handler),
    });
    await headless.get('agent_start')({}, { ...uiContext, hasUI: false });
    await headless.get('session_shutdown')({}, { ...uiContext, hasUI: false });
    const shutdownOnly = new Map();
    createCharExtension({ hookBinary: join(root, 'missing-hook'), eventsFile: '/dev/null/events' })({
      on: (name, handler) => shutdownOnly.set(name, handler),
    });
    await shutdownOnly.get('session_shutdown')({}, uiContext);
  } finally {
    process.stderr.write = stderrWrite;
    process.stdout.write = stdoutWrite;
  }
  assert.equal(terminalOutput, '', 'failed append leaked text into the Pi terminal');
  assert.equal(notices.length, 1, 'write failure must use one Pi-rendered notification');
  assert.equal(notices[0][1], 'warning');
  assert.equal(await readFile(stream, 'utf8'), content, 'failed append changed the observation stream');

  // Optional installed-Pi compatibility check: real loader and dispatch, with an in-memory session.
  if (process.env.CHAR_PI_PACKAGE) {
    const base = resolve(process.env.CHAR_PI_PACKAGE);
    const { loadExtensions } = await import(pathToFileURL(join(base, 'dist/core/extensions/loader.js')));
    const { ExtensionRunner } = await import(pathToFileURL(join(base, 'dist/core/extensions/runner.js')));
    const { SessionManager } = await import(pathToFileURL(join(base, 'dist/core/session-manager.js')));
    const loaded = await loadExtensions([join(extensionDir, 'index.js')], root);
    assert.equal(loaded.errors.length, 0, JSON.stringify(loaded.errors));
    const manager = SessionManager.inMemory(root);
    const runner = new ExtensionRunner(loaded.extensions, loaded.runtime, root, manager, {});
    const errors = [];
    runner.onError(e => errors.push(e));
    await runner.emit({ type: 'agent_start' });
    await runner.emitMessageEnd({ type: 'message_end', message: { role: 'assistant', stopReason: 'stop', content: [] } });
    await runner.emit({ type: 'agent_settled' });
    await runner.emit({ type: 'session_shutdown', reason: 'quit' });
    assert.equal(errors.length, 0, JSON.stringify(errors));
    const native = (await readFile(stream, 'utf8')).trim().split('\n').slice(records.length).map(JSON.parse);
    assert.deepEqual(native.map(r => Object.keys(r.state)[0] === 'stopped' ? 'settled' : Object.keys(r.state)[0]), ['running', 'settled', 'closed']);
    assert(native.every(r => r.key.nativeID === manager.getSessionId()));
    assert.equal(native[1].state.stopped._0, 'turnEnded');
    console.log('Pi native loader/runner contract passed');
  }
  console.log('Pi extension: direct Warp, tmux metadata, retry settlement, UI pause/resume, shutdown, privacy, explicit installer and TUI-safe failure passed');
} finally {
  for (const key of terminalKeys) { if (previousTerminal[key] === undefined) delete process.env[key]; else process.env[key] = previousTerminal[key]; }
  await rm(root, { recursive: true, force: true });
}
