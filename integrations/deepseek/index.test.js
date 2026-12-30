import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, writeFileSync, chmodSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { apply, observe, classify, isDesktopHostRuntime } from './index.js';

function context(root, optionalServices = {}) {
  const handlers = new Map();
  const optionsByEvent = new Map();
  const effects = [];
  const base = {
    agents: { roots: () => [{ session: root }] },
    logger: { warn() {} },
    get(name) { return optionalServices[name]; },
    on(name, fn, options) {
      handlers.set(name, fn);
      optionsByEvent.set(name, options);
    },
    effect(fn) { effects.push(fn()); },
  };
  // Mirror real @deepseek-ai/cordis Context Proxy: reading any uninjected property throws!
  const proxy = new Proxy(base, {
    get(target, prop, receiver) {
      if (typeof prop === 'symbol' || Reflect.has(target, prop)) {
        return Reflect.get(target, prop, receiver);
      }
      throw new Error(`cannot get property "${String(prop)}" without inject`);
    },
  });
  return { ctx: proxy, handlers, optionsByEvent, effects };
}

test('Desktop host provenance rejects CLI and Web profiles', () => {
  const desktop = { argv:['node','/image/node_modules/@deepseek-ai/dsh-desktop-host/lib/index.js'], connected:true, send(){} };
  assert.equal(isDesktopHostRuntime(desktop), true);
  assert.equal(isDesktopHostRuntime({...desktop, argv:['node','/image/node_modules/@deepseek-ai/dsh-desktop-host/lib/cli.js']}), false);
  assert.equal(isDesktopHostRuntime({...desktop, connected:false}), false);
  assert.equal(isDesktopHostRuntime({...desktop, send:undefined}), false);
  assert.throws(() => apply({},{}), /native Desktop IPC host/);
});

test('structured lifecycle reasons only', () => {
  for (const [reason, result] of [['completed','turnEnded'], ['aborted','unclassified'], ['max-tokens','unclassified']]) {
    assert.equal(classify({ type:'turn/end', data:{ reason:{kind:reason} } }), result);
  }
  for (const [code,result] of [['RATE_LIMIT','rateLimit'], ['CONTEXT_WINDOW_EXCEEDED','contextExhausted'], ['UNKNOWN','failure']]) {
    assert.equal(classify({ type:'turn/end', data:{reason:{kind:'error',error:{code}}} }), result);
  }
  assert.equal(classify({type:'assistant/message',data:{text:'rate limit'}}),null);
  assert.equal(classify({type:'turn/end',data:{}}),null);
});

test('root-only native subscriptions, actual question, pending timeout and private metadata', async () => {
  const dir = mkdtempSync(join(tmpdir(),'char-deepseek-'));
  try {
    const output = join(dir,'output.jsonl');
    const binary = join(dir,'hook');
    writeFileSync(binary, '#!/usr/bin/env python3\nimport os,sys\nfd=os.open(os.environ["CHAR_HOOK_EVENTS"],os.O_WRONLY|os.O_CREAT|os.O_APPEND,0o600)\nos.write(fd,sys.stdin.buffer.read()+b"\\n")\nos.close(fd)\n');
    chmodSync(binary,0o700);
    const root = {id:'root',header:{}};
    const { ctx, handlers } = context(root);
    observe(ctx,{hookBinary:binary,eventsFile:output});
    assert.equal(handlers.get('user-questions/request') !== undefined, true);
    handlers.get('session/event')({id:'child',header:{origin:'subagent'}},{type:'turn/end',time:100,data:{reason:{kind:'completed'}}});
    handlers.get('session/event')(root,{type:'approval/asked',time:101,data:{secret:'do not store'}});
    const reason = Object.assign(new Error('timeout'),{code:'ASK_TIMED_OUT'});
    await assert.rejects(handlers.get('user-questions/request')({agent:{session:root},wait:{callId:'q'}},async()=>{throw reason;}), reason);
    handlers.get('session/event')(root,{type:'turn/end',time:102,data:{reason:{kind:'completed'}}});
    handlers.get('session/event')(root,{type:'user/message',time:103,data:{source:{kind:'user-question-reply',callId:'q'}}});
    handlers.get('session/event')(root,{type:'turn/end',time:104,data:{reason:{kind:'completed'}}});
    handlers.get('session/disposed')(root);
    const text = readFileSync(output,'utf8');
    const events = text.trim().split('\n').map(JSON.parse);
    assert.equal(events.length,5);
    assert.equal(events.filter(e=>e.state.stopped?._0==='turnEnded').length,1);
    assert.ok(events.every(e=>e.key.nativeID==='root' && e.key.workEnd==='deepseekDesktop'));
    assert.ok(!text.includes('secret') && !text.includes('child') && !text.includes('timeout'));
    assert.ok(events.some(e=>e.state.stopped?._0==='question') && events.some(e=>e.state.closed));
  } finally { rmSync(dir,{recursive:true,force:true}); }
});

test('Magic Bubble socket bridge delivers approval/request and user-questions/request with verified receipts', async () => {
  const { readdirSync } = await import('node:fs');
  const { createConnection } = await import('node:net');
  const { createInterface } = await import('node:readline');
  const dir = mkdtempSync(join(tmpdir(), 'char-deepseek-fb-'));
  try {
    const output = join(dir, 'events.jsonl');
    const fbDir = join(dir, 'fb');
    const root = { id: 'root-sess', header: {} };
    const continuedCalls = [];
    const { ctx, handlers, optionsByEvent, effects } = context(root, {
      userQuestions: {
        continued: () => [{ callId: 'call-q-timeout' }],
        answer(_agent, callId, batch) {
          continuedCalls.push({ callId, batch });
          return true;
        },
      },
    });
    const bridge = observe(ctx, { eventsFile: output, feedbackDirectory: fbDir });
    assert.equal(optionsByEvent.get('approval/request')?.prepend, true);
    assert.equal(optionsByEvent.get('user-questions/request')?.prepend, true);
    assert.equal(effects.length, 1);
    try {
      await new Promise(r => setTimeout(r, 40));
      const markerName = readdirSync(fbDir).find(f => f.endsWith('.sock.json'));
      assert.ok(markerName, 'expected socket marker in feedbackDirectory');
      const marker = JSON.parse(readFileSync(join(fbDir, markerName), 'utf8'));

      const sock = createConnection(marker.socketPath);
      const frames = [];
      const pending = new Map();
      let seq = 0;
      createInterface({ input: sock }).on('line', line => {
        const msg = JSON.parse(line);
        if (msg.id && pending.has(msg.id)) {
          const p = pending.get(msg.id);
          pending.delete(msg.id);
          if (msg.error) p.reject(new Error(msg.error));
          else p.resolve(msg.result);
        } else {
          frames.push(msg);
        }
      });
      const rpc = (method, params = {}) => new Promise((resolve, reject) => {
        const id = String(++seq);
        pending.set(id, { resolve, reject });
        sock.write(JSON.stringify({ id, token: marker.token, method, params }) + '\n');
      });

      await rpc('subscribe');

      // 1. Approval waterfall + durable approval/decided receipt
      handlers.get('session/event')(root, { type: 'approval/asked', time: 1000, data: { id: 'appr-1', toolName: 'bash', reason: 'Run build' } });
      let nativeApprovalSettled = false;
      const approvalPromise = handlers.get('approval/request')(
        { agent: { session: root }, toolName: 'bash', reason: 'Run build' },
        () => new Promise(() => { nativeApprovalSettled = false; }),
      ).then(outcome => {
        handlers.get('session/event')(root, { type: 'approval/decided', time: 1010, data: { id: 'appr-1', outcome } });
        return outcome;
      });

      await new Promise(r => setTimeout(r, 30));
      const apprFb = frames.find(f => f.feedback?.requestID === 'appr-1')?.feedback;
      assert.ok(apprFb, 'expected approval feedback push frame');
      assert.equal((await rpc('feedback.check', { nativeID: 'root-sess', requestID: 'appr-1', revision: apprFb.revision })).valid, true);
      const apprSub = await rpc('feedback.submit', {
        nativeID: 'root-sess',
        requestID: 'appr-1',
        revision: apprFb.revision,
        submissionID: 'sub-appr-1',
        answers: { decision: { selected: ['allow'] } },
      });
      assert.equal(apprSub.status, 'accepted');
      assert.equal(await approvalPromise, 'allowed-once');
      assert.equal(nativeApprovalSettled, false);

      // 2. Questionnaire waterfall answer
      const questionPromise = handlers.get('user-questions/request')(
        {
          agent: { session: root },
          wait: { callId: 'call-q1', timed: true },
          questions: [{
            id: 'lang',
            header: 'Stack',
            question: 'Which language?',
            options: [{ label: 'Swift', description: 'macOS native' }, { label: 'Rust', description: 'CLI' }],
            multiSelect: false,
          }],
        },
        () => new Promise(() => {}),
      );

      await new Promise(r => setTimeout(r, 30));
      const qFb = frames.find(f => f.feedback?.requestID === 'dsh-q-call-q1')?.feedback;
      assert.ok(qFb, 'expected questionnaire feedback push frame');
      const qSub = await rpc('feedback.submit', {
        nativeID: 'root-sess',
        requestID: qFb.requestID,
        revision: qFb.revision,
        submissionID: 'sub-q-1',
        answers: { lang: { selected: ['opt_0'] } },
      });
      assert.equal(qSub.status, 'accepted');
      assert.deepEqual(await questionPromise, { answers: [{ id: 'lang', selected: ['Swift'] }] });

      // 3. Timed-out question transitioning to continued mode via ctx.get('userQuestions') without inject throw
      const timeoutErr = Object.assign(new Error('ask timeout'), { code: 'ASK_TIMED_OUT' });
      await assert.rejects(
        handlers.get('user-questions/request')(
          {
            agent: { session: root },
            wait: { callId: 'call-q-timeout', timed: true },
            questions: [{ id: 'note', question: 'Provide note?', options: [] }],
          },
          async () => { throw timeoutErr; },
        ),
        timeoutErr,
      );
      await new Promise(r => setTimeout(r, 20));
      const contFb = frames.find(f => f.feedback?.requestID === 'dsh-q-call-q-timeout')?.feedback;
      assert.ok(contFb, 'expected continued shortReply feedback frame');
      assert.equal((await rpc('feedback.check', { nativeID: 'root-sess', requestID: contFb.requestID, revision: contFb.revision })).valid, true);
      const contSub = await rpc('feedback.submit', {
        nativeID: 'root-sess',
        requestID: contFb.requestID,
        revision: contFb.revision,
        submissionID: 'sub-q-cont-1',
        answers: { note: { selected: [], text: 'ship it' } },
      });
      assert.equal(contSub.status, 'accepted');
      assert.deepEqual(continuedCalls, [{ callId: 'call-q-timeout', batch: { answers: [{ id: 'note', selected: [], custom: 'ship it' }] } }]);

      sock.destroy();
    } finally {
      bridge?.close();
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
