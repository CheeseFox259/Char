import { observation, appendObservation } from './event-writer.mjs';
import { createServer } from 'node:net';
import { randomUUID, createHash } from 'node:crypto';
import { mkdirSync, lstatSync, chmodSync, writeFileSync, unlinkSync } from 'node:fs';
import { isAbsolute, join } from 'node:path';

export const inject = ['agents'];

const FRAME_LIMIT = 256 * 1024;

export function classify(event) {
  switch (event.type) {
    case 'turn/start': return 'running';
    case 'approval/asked': return 'approval';
    case 'approval/decided': return 'running';
    case 'turn/end': {
      const reason = event.data?.reason;
      switch (reason?.kind) {
        case 'completed': return 'turnEnded';
        case 'error':
          if (reason.error?.code === 'RATE_LIMIT') return 'rateLimit';
          if (reason.error?.code === 'CONTEXT_WINDOW_EXCEEDED') return 'contextExhausted';
          return 'failure';
        case 'aborted': case 'blocked': case 'max-tokens': return 'unclassified';
        default: return null;
      }
    }
    default: return null;
  }
}

export function isDesktopHostRuntime(runtime = process) {
  return runtime.argv?.[1]?.replaceAll('\\', '/').endsWith('/@deepseek-ai/dsh-desktop-host/lib/index.js') === true
    && runtime.connected === true && typeof runtime.send === 'function';
}

export const apply = (ctx, config) => {
  if (!isDesktopHostRuntime()) throw new Error('Char DeepSeek observer requires the native Desktop IPC host');
  observe(ctx, config);
};

function getOptionalService(ctx, name) {
  if (typeof ctx.get === 'function') return ctx.get(name);
  return ctx[name];
}

function canonical(value) {
  if (Array.isArray(value)) return '[' + value.map(canonical).join(',') + ']';
  if (value && typeof value === 'object') {
    return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + canonical(value[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

function ensurePrivateDir(dirPath) {
  mkdirSync(dirPath, { recursive: true, mode: 0o700 });
  const info = lstatSync(dirPath);
  if (!info.isDirectory() || info.isSymbolicLink() || info.uid !== process.getuid() || (info.mode & 0o077)) {
    throw new Error('Private feedback directory required');
  }
}

function startHostBridge(feedbackDirectory) {
  ensurePrivateDir(feedbackDirectory);
  const socketDir = `/tmp/char-deepseek-${process.getuid()}`;
  ensurePrivateDir(socketDir);
  const token = randomUUID();
  const socketPath = join(socketDir, `${process.pid}-${token.slice(0, 16)}.sock`);
  const markerPath = join(feedbackDirectory, `${process.pid}-${token}.sock.json`);
  const clients = new Set();
  const records = new Map();
  const receipts = new Map();
  const latestEvents = new Map();
  let closed = false;

  function trim(map, limit = 64) {
    while (map.size > limit) map.delete(map.keys().next().value);
  }

  function send(client, value) {
    const line = JSON.stringify(value) + '\n';
    if (Buffer.byteLength(line) > FRAME_LIMIT || client.writableLength > FRAME_LIMIT) {
      client.destroy();
      return;
    }
    client.write(line);
  }

  function publish(value) {
    for (const client of clients) send(client, value);
  }

  function publishEvent(nativeID, state, timeMs, reason, intervention) {
    const timestamp = new Date(timeMs).toISOString();
    const evt = {
      workEnd: 'deepseekDesktop',
      nativeID,
      timestamp,
      state,
      target: { bundleIdentifier: 'com.deepseek.dsh' },
      ...(reason ? { reason } : {}),
      ...(intervention ? { intervention } : {}),
    };
    if (state === 'closed') latestEvents.delete(nativeID);
    else {
      latestEvents.set(nativeID, evt);
      trim(latestEvents, 64);
    }
    publish({ event: evt });
    return timestamp;
  }

  function snapshot(client) {
    const observedAt = new Date().toISOString();
    for (const r of records.values()) {
      if (r.status !== 'pending' || !r.isLive()) continue;
      send(client, {
        event: {
          workEnd: 'deepseekDesktop',
          nativeID: r.nativeID,
          timestamp: observedAt,
          state: 'stopped',
          reason: r.feedback.kind === 'approval' ? 'approval' : 'question',
          target: { bundleIdentifier: 'com.deepseek.dsh' },
          liveSnapshot: true,
        },
      });
      send(client, { feedback: { ...r.feedback, stoppedAt: observedAt } });
    }
  }

  async function command(method, params) {
    const r = records.get(params.requestID);
    const base = {
      requestID: params.requestID,
      revision: params.revision,
      ...(params.submissionID ? { submissionID: params.submissionID } : {}),
    };
    const matchesIdentity = Boolean(
      r && params.nativeID === r.nativeID && params.revision === r.feedback.revision
    );

    if (method === 'feedback.handoff') return {};
    if (method === 'feedback.check') {
      return {
        ...base,
        valid: !closed && matchesIdentity && r.status === 'pending' && r.isLive(),
      };
    }

    const identity = `${params.nativeID}/${params.requestID}/${params.revision}`;
    const signature = createHash('sha256').update(canonical(params)).digest('hex');
    const prior = receipts.get(params.submissionID);

    if (method === 'feedback.result') {
      return { ...base, status: prior && prior.identity === identity ? prior.status : 'unknown' };
    }
    if (method !== 'feedback.submit') throw new Error('Unsupported DeepSeek bridge method');
    if (typeof params.submissionID !== 'string' || !params.submissionID || params.submissionID.length > 1024) {
      return { ...base, status: 'rejected' };
    }
    if (prior) {
      return { ...base, status: prior.signature === signature ? prior.status : 'rejected' };
    }
    if (closed || !matchesIdentity || !r.isLive()) {
      return { ...base, status: 'expired' };
    }
    if (r.status !== 'pending') {
      return { ...base, status: r.status === 'accepted' ? 'expired' : r.status };
    }

    let prepared;
    try {
      prepared = r.prepareAnswer(params.answers || {});
    } catch {
      return { ...base, status: 'rejected' };
    }

    r.status = 'submitting';
    const receipt = { identity, signature, status: 'unknown' };
    receipts.set(params.submissionID, receipt);
    trim(receipts, 64);

    try {
      const status = await r.deliver(prepared);
      receipt.status = status;
      r.status = status;
      if (status === 'accepted') {
        publishEvent(r.nativeID, 'running', Date.now(), undefined, 'userInput');
      }
    } catch {
      receipt.status = 'unknown';
      r.status = 'unknown';
    }
    return { ...base, status: receipt.status };
  }

  const server = createServer(client => {
    if (clients.size >= 4) {
      client.destroy();
      return;
    }
    clients.add(client);
    client.unref();
    let buffer = '';
    client.setEncoding('utf8');
    client.on('data', chunk => {
      buffer += chunk;
      if (Buffer.byteLength(buffer) > FRAME_LIMIT) {
        client.destroy();
        return;
      }
      let nl;
      while ((nl = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, nl);
        buffer = buffer.slice(nl + 1);
        let req;
        try {
          req = JSON.parse(line);
          if (req.token !== token) throw new Error('Invalid token');
          if (req.method === 'subscribe') {
            send(client, { id: req.id, result: {} });
            snapshot(client);
          } else {
            command(req.method, req.params || {}).then(
              result => send(client, { id: req.id, result }),
              () => send(client, { id: req.id, error: 'DeepSeek feedback request failed' }),
            );
          }
        } catch {
          send(client, { id: req?.id, error: 'DeepSeek feedback request failed' });
        }
      }
    });
    client.on('error', () => {});
    client.on('close', () => clients.delete(client));
  });

  server.listen(socketPath, () => {
    if (closed) return;
    try {
      chmodSync(socketPath, 0o600);
      writeFileSync(
        markerPath,
        JSON.stringify({ version: 1, token, processID: process.pid, socketPath }),
        { mode: 0o600, flag: 'wx' },
      );
    } catch {
      close();
    }
  });
  server.unref();

  function close() {
    if (closed) return;
    closed = true;
    for (const r of records.values()) {
      if (r.status === 'pending') r.status = 'canceled';
    }
    for (const c of clients) c.destroy();
    clients.clear();
    try { server.close(); } catch {}
    try { unlinkSync(markerPath); } catch {}
    try { unlinkSync(socketPath); } catch {}
  }

  return {
    records,
    publishEvent,
    publishFeedback(record) {
      records.set(record.feedback.requestID, record);
      trim(records, 64);
      publish({ feedback: record.feedback });
    },
    expireSession(nativeID) {
      for (const r of records.values()) {
        if (r.nativeID === nativeID && r.status === 'pending') r.status = 'canceled';
      }
    },
    close,
  };
}

function buildQuestionForm(nativeID, requestID, stoppedAt, rawQuestions) {
  if (!Array.isArray(rawQuestions) || rawQuestions.length < 1 || rawQuestions.length > 32) return null;
  if (rawQuestions.length === 1 && (!Array.isArray(rawQuestions[0].options) || rawQuestions[0].options.length === 0)) {
    const q = rawQuestions[0];
    if (typeof q?.id !== 'string' || !q.id || typeof q?.question !== 'string' || !q.question.trim()) return null;
    const prompt = [q.header ? `[${q.header}] ${q.question.trim()}` : q.question.trim(), q.detail].filter(Boolean).join('\n');
    return {
      feedback: {
        workEnd: 'deepseekDesktop',
        nativeID,
        requestID,
        revision: randomUUID(),
        stoppedAt,
        kind: 'shortReply',
        title: 'DeepSeek Harness 提问',
        detail: '',
        questions: [{
          id: q.id,
          prompt,
          options: [],
          multiple: false,
          required: true,
          allowsText: true,
          defaults: [],
        }],
      },
      specs: [{ id: q.id, multiple: false, optionLabels: new Map(), shortReply: true }],
    };
  }

  const questions = [];
  const specs = [];
  for (const q of rawQuestions) {
    if (typeof q?.id !== 'string' || !q.id || typeof q?.question !== 'string' || !q.question.trim()) return null;
    const rawOpts = Array.isArray(q.options) ? q.options : [];
    const options = [];
    const optionLabels = new Map();
    for (let i = 0; i < rawOpts.length; i++) {
      const opt = rawOpts[i];
      if (typeof opt?.label !== 'string' || !opt.label.trim()) return null;
      const optID = `opt_${i}`;
      options.push({ id: optID, title: opt.label.trim(), detail: typeof opt.description === 'string' ? opt.description : '' });
      optionLabels.set(optID, opt.label);
    }
    const multiple = Boolean(q.multiSelect);
    const prompt = [q.header ? `[${q.header}] ${q.question.trim()}` : q.question.trim(), q.detail].filter(Boolean).join('\n');
    questions.push({
      id: q.id,
      prompt,
      options,
      multiple,
      required: true,
      allowsText: true,
      defaults: [],
    });
    specs.push({ id: q.id, multiple, optionLabels, shortReply: options.length === 0 });
  }
  return {
    feedback: {
      workEnd: 'deepseekDesktop',
      nativeID,
      requestID,
      revision: randomUUID(),
      stoppedAt,
      kind: 'questionnaire',
      title: 'DeepSeek Harness 提问',
      detail: '',
      questions,
    },
    specs,
  };
}

function parseDeepSeekQuestionAnswers(specs, answers) {
  if (!answers || typeof answers !== 'object') throw new Error('Invalid answers');
  const allowedIds = new Set(specs.map(s => s.id));
  for (const key of Object.keys(answers)) {
    if (!allowedIds.has(key)) throw new Error('Unexpected question key');
  }
  const batch = [];
  for (const spec of specs) {
    const ans = answers[spec.id];
    if (!ans || typeof ans !== 'object') throw new Error('Missing answer');
    const selectedIDs = Array.isArray(ans.selected) ? ans.selected : [];
    const customText = typeof ans.text === 'string' ? ans.text.trim() : '';
    if (Buffer.byteLength(customText, 'utf8') > 32768) throw new Error('Custom answer too large');
    const labels = selectedIDs.map(id => {
      if (!spec.optionLabels.has(id)) throw new Error('Unknown option');
      return spec.optionLabels.get(id);
    });
    if (spec.shortReply) {
      if (labels.length > 0 || !customText) throw new Error('Short reply requires text');
      batch.push({ id: spec.id, selected: [], custom: customText });
    } else if (spec.multiple) {
      if (labels.length === 0 && !customText) throw new Error('Multi-select answer empty');
      batch.push({ id: spec.id, selected: labels, ...(customText ? { custom: customText } : {}) });
    } else {
      if (labels.length > 0 && customText) throw new Error('Single-select mutex violation');
      if (labels.length === 1) batch.push({ id: spec.id, selected: labels });
      else if (customText) batch.push({ id: spec.id, selected: [], custom: customText });
      else throw new Error('Single-select answer required');
    }
  }
  return { answers: batch };
}

export function observe(ctx, config) {
  if (!config || !isAbsolute(config.eventsFile ?? '')) {
    throw new Error('Char observer requires an absolute eventsFile path');
  }
  if (config.feedbackDirectory !== undefined && !isAbsolute(config.feedbackDirectory)) {
    throw new Error('Char observer feedbackDirectory must be an absolute path');
  }
  const bridge = config.feedbackDirectory ? startHostBridge(config.feedbackDirectory) : null;
  if (bridge && typeof ctx.effect === 'function') {
    ctx.effect(() => () => bridge.close(), 'char: deepseek feedback bridge');
  }

  const knownRoots = new WeakSet();
  const pendingQuestions = new WeakMap();
  const lastAskedApproval = new WeakMap();
  const approvalWaiters = new Map();
  const questionRecordsByCall = new Map();
  let warned = false;

  const root = (session) => {
    if (!session || session.header?.origin === 'subagent') return false;
    if (ctx.agents.roots().some(agent => agent.session === session)) {
      knownRoots.add(session);
      return true;
    }
    return false;
  };

  const report = (session, kind, time = Date.now(), emitToBridge = true) => {
    if (!kind || typeof session.id !== 'string' || !Number.isFinite(time)) return null;
    try {
      appendObservation(
        config.eventsFile,
        observation('deepseekDesktop', session.id, { bundleIdentifier: 'com.deepseek.dsh' }, time, kind),
      );
    } catch {
      if (!warned) {
        ctx.logger.warn('Char observation could not append local metadata');
        warned = true;
      }
    }
    if (bridge && emitToBridge) {
      if (kind === 'running' || kind === 'closed') {
        return bridge.publishEvent(session.id, kind, time);
      }
      return bridge.publishEvent(session.id, 'stopped', time, kind);
    }
    return new Date(time).toISOString();
  };

  ctx.on('session/event', (session, event) => {
    if (!root(session)) return;
    if (event.type === 'approval/asked' && typeof event.data?.id === 'string') {
      lastAskedApproval.set(session, event.data.id);
    }
    if (event.type === 'approval/decided' && typeof event.data?.id === 'string') {
      const waiter = approvalWaiters.get(event.data.id);
      if (waiter) {
        approvalWaiters.delete(event.data.id);
        waiter(event.data.outcome);
      }
    }
    const pending = pendingQuestions.get(session);
    if (event.type === 'user/message' && event.data?.source?.kind === 'user-question-reply') {
      const callId = event.data.source.callId;
      pending?.delete(callId);
      const qRec = questionRecordsByCall.get(`${session.id}:${String(callId)}`);
      if (qRec && qRec.status === 'pending') qRec.status = 'externallyAnswered';
      questionRecordsByCall.delete(`${session.id}:${String(callId)}`);
      report(session, 'running', event.time);
      return;
    }
    const kind = classify(event);
    if (kind === 'turnEnded' && pending?.size) return;
    if (bridge && kind === 'approval') {
      // Write file fallback immediately; live socket bridge emits matched stoppedAt with feedback in approval/request.
      report(session, kind, event.time, false);
      return;
    }
    report(session, kind, event.time);
  });

  ctx.on('session/disposed', session => {
    if (knownRoots.has(session)) {
      bridge?.expireSession(session.id);
      report(session, 'closed');
    }
  });

  if (bridge) {
    ctx.on('approval/request', async (req, next) => {
      const session = req?.agent?.session;
      if (!session || !root(session)) return next();
      const now = Date.now();
      const stoppedAt = bridge.publishEvent(session.id, 'stopped', now, 'approval');
      const approvalID = lastAskedApproval.get(session) || `approval-${randomUUID()}`;
      const toolName = typeof req.toolName === 'string' && req.toolName ? req.toolName : '工具操作';
      const reasonText = typeof req.reason === 'string' ? req.reason : '';

      let resolveChar;
      const charPromise = new Promise(resolve => { resolveChar = resolve; });
      const nativePromise = Promise.resolve().then(next);

      let settledByChar = false;
      const record = {
        nativeID: session.id,
        status: 'pending',
        feedback: {
          workEnd: 'deepseekDesktop',
          nativeID: session.id,
          requestID: String(approvalID),
          revision: randomUUID(),
          stoppedAt,
          kind: 'approval',
          title: `DeepSeek Harness · ${toolName}`,
          detail: reasonText,
          questions: [{
            id: 'decision',
            prompt: reasonText ? `允许执行 ${toolName}？\n${reasonText}` : `允许执行 ${toolName}？`,
            options: [
              { id: 'allow', title: '允许本次执行', detail: '向 DeepSeek Harness 返回 allowed-once' },
              { id: 'deny', title: '拒绝', detail: '向 DeepSeek Harness 返回 rejected' },
            ],
            multiple: false,
            required: true,
            allowsText: false,
            defaults: [],
          }],
        },
        isLive() {
          return !req.signal?.aborted && root(session);
        },
        prepareAnswer(answers) {
          const dec = answers?.decision;
          const selected = dec?.selected ?? [];
          if (!dec || Object.keys(answers).length !== 1 || dec.text || !Array.isArray(selected) || selected.length !== 1) {
            throw new Error('Invalid approval choice');
          }
          if (selected[0] === 'allow') return 'allowed-once';
          if (selected[0] === 'deny') return 'rejected';
          throw new Error('Unknown approval option');
        },
        async deliver(expectedOutcome) {
          if (!this.isLive()) return 'expired';
          let confirmDecided;
          const decidedPromise = new Promise(r => { confirmDecided = r; });
          if (lastAskedApproval.get(session) === approvalID) {
            approvalWaiters.set(approvalID, confirmDecided);
          }
          settledByChar = true;
          resolveChar(expectedOutcome);
          if (!approvalWaiters.has(approvalID)) {
            await Promise.resolve();
            return 'accepted';
          }
          let timer;
          try {
            const actual = await Promise.race([
              decidedPromise,
              new Promise((_, reject) => {
                timer = setTimeout(() => reject(new Error('Approval receipt timeout')), 2000);
                timer.unref?.();
              }),
            ]);
            return actual === expectedOutcome ? 'accepted' : 'unknown';
          } catch {
            return 'unknown';
          } finally {
            clearTimeout(timer);
            approvalWaiters.delete(approvalID);
          }
        },
      };

      const onAbort = () => {
        if (record.status === 'pending') record.status = 'canceled';
      };
      req.signal?.addEventListener?.('abort', onAbort, { once: true });
      bridge.publishFeedback(record);

      nativePromise.then(
        outcome => {
          if (!settledByChar && record.status === 'pending') {
            record.status = outcome === 'cancelled' || outcome === 'unavailable' ? 'canceled' : 'externallyAnswered';
          }
        },
        () => {
          if (!settledByChar && record.status === 'pending') record.status = 'canceled';
        },
      );

      try {
        return await Promise.race([nativePromise, charPromise]);
      } finally {
        req.signal?.removeEventListener?.('abort', onAbort);
      }
    }, { prepend: true });
  }

  ctx.on('user-questions/request', async (request, next) => {
    if (!request.agent || !root(request.agent.session)) return next();
    const session = request.agent.session;
    const callID = request.wait?.callId ?? Symbol('question');
    const pending = pendingQuestions.get(session) ?? new Set();
    pending.add(callID);
    pendingQuestions.set(session, pending);
    const now = Date.now();
    const stoppedAt = report(session, 'question', now);

    const requestID = typeof callID === 'string' && callID ? `dsh-q-${callID}` : `dsh-q-${randomUUID()}`;
    const built = bridge ? buildQuestionForm(session.id, requestID, stoppedAt, request.questions) : null;
    if (!bridge || !built) {
      try {
        const result = await next();
        pending.delete(callID);
        report(session, 'running');
        return result;
      } catch (error) {
        if (error?.code !== 'ASK_TIMED_OUT') {
          pending.delete(callID);
          report(session, 'running');
        }
        throw error;
      }
    }

    let resolveChar;
    const charPromise = new Promise(resolve => { resolveChar = resolve; });
    const nativePromise = Promise.resolve().then(next);
    let settledByChar = false;
    let mode = 'open';

    const record = {
      nativeID: session.id,
      status: 'pending',
      feedback: built.feedback,
      isLive() {
        if (!root(session)) return false;
        if (mode === 'open') return !request.signal?.aborted && pending.has(callID);
        const userQuestions = getOptionalService(ctx, 'userQuestions');
        if (mode === 'continued' && typeof callID === 'string' && typeof userQuestions?.answer === 'function') {
          if (typeof userQuestions.continued === 'function') {
            return userQuestions.continued(request.agent).some(q => q.callId === callID);
          }
          return pending.has(callID);
        }
        return false;
      },
      prepareAnswer(answers) {
        return parseDeepSeekQuestionAnswers(built.specs, answers);
      },
      async deliver(batch) {
        if (!this.isLive()) return 'expired';
        if (mode === 'open') {
          settledByChar = true;
          resolveChar(batch);
          await Promise.resolve();
          return request.signal?.aborted ? 'unknown' : 'accepted';
        }
        const userQuestions = getOptionalService(ctx, 'userQuestions');
        if (mode === 'continued' && typeof callID === 'string' && typeof userQuestions?.answer === 'function') {
          const accepted = userQuestions.answer(request.agent, callID, batch);
          if (accepted) {
            pending.delete(callID);
            questionRecordsByCall.delete(`${session.id}:${callID}`);
            return 'accepted';
          }
          return 'expired';
        }
        return 'expired';
      },
    };

    if (typeof callID === 'string') {
      questionRecordsByCall.set(`${session.id}:${callID}`, record);
    }
    bridge.publishFeedback(record);

    try {
      const winner = await Promise.race([
        nativePromise.then(val => ({ source: 'native', val })),
        charPromise.then(val => ({ source: 'char', val })),
      ]);
      pending.delete(callID);
      if (typeof callID === 'string') questionRecordsByCall.delete(`${session.id}:${callID}`);
      if (winner.source === 'native' && !settledByChar && record.status === 'pending') {
        record.status = 'externallyAnswered';
      }
      report(session, 'running');
      return winner.val;
    } catch (error) {
      if (error?.code === 'ASK_TIMED_OUT') {
        const userQuestions = getOptionalService(ctx, 'userQuestions');
        if (typeof callID === 'string' && typeof userQuestions?.answer === 'function') {
          mode = 'continued';
        } else if (record.status === 'pending') {
          record.status = 'expired';
        }
      } else {
        pending.delete(callID);
        if (typeof callID === 'string') questionRecordsByCall.delete(`${session.id}:${callID}`);
        if (record.status === 'pending') record.status = 'canceled';
        report(session, 'running');
      }
      throw error;
    }
  }, { prepend: true });

  return bridge;
}
