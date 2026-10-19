/** Bridges existing Pi UI promises; does not create a second agent or send keys. */
import { createServer } from 'node:net';
import { randomUUID, createHash } from 'node:crypto';
import { mkdir, lstat, chmod, writeFile, unlink } from 'node:fs/promises';
import { join } from 'node:path';
import { terminalTarget } from './event-writer.mjs';
import { toolRequest, guardRequest, matchesFactory } from './custom-requests.mjs';
const LIMIT = 256 * 1024;
const WRAPPED = Symbol.for('char.pi.ui.bridge');
function canonical(value) {
  if (Array.isArray(value)) return '['+value.map(canonical).join(',')+']';
  if (value && typeof value === 'object') return '{'+Object.keys(value).sort().map(key => JSON.stringify(key)+':'+canonical(value[key])).join(',')+'}';
  return JSON.stringify(value);
}
export async function createFeedbackBridge(ctx, directory, isActive) {
  await mkdir(directory, { recursive: true, mode: 0o700 });
  const info = await lstat(directory);
  if (!info.isDirectory() || info.isSymbolicLink() || info.uid !== process.getuid() || (info.mode & 0o077)) throw Error('Private feedback directory required');
  const nativeID = ctx.sessionManager.getSessionId();
  if (Object.isFrozen(ctx.ui) || ['select', 'confirm', 'input'].some(k => Object.getOwnPropertyDescriptor(ctx.ui, k)?.writable === false)) throw Error('Pi UI context is not writable');
  const socketDirectory = `/tmp/char-pi-${process.getuid()}`;
  await mkdir(socketDirectory, { recursive: true, mode: 0o700 });
  const socketInfo = await lstat(socketDirectory);
  if (!socketInfo.isDirectory() || socketInfo.isSymbolicLink() || socketInfo.uid !== process.getuid() || socketInfo.mode & 0o077) throw Error('Private socket directory required');
  const token = randomUUID(); const socketPath = join(socketDirectory, `${process.pid}-${token.slice(0, 16)}.sock`);
  const marker = join(directory, `${process.pid}-${token}.sock.json`); const clients = new Set(); const records = new Map(); const receipts = new Map();
  const originals = new Map(); const wrappers = new Map(); let closed = false; let currentEvent;
  const customRequests = new Map();
  let invokingOriginal = 0;
  function callOriginal(original,args) {
    invokingOriginal++;
    try { return original.apply(ctx.ui,args); } finally { invokingOriginal--; }
  }
  function replacingDialog() {
    const existing=[...records.values()].filter(r=>(r.status === 'pending' || r.status === 'submitting') && !r.uiClosed);
    for (const r of existing) if(r.status === 'pending')r.status='expired';
    return existing.length > 0;
  }
  const target = terminalTarget({ bundleIdentifier: 'dev.warp.Warp-Stable', processID: process.pid,
    sourcePath: ctx.sessionManager.getSessionFile(), ...(process.env.TMUX_PANE ? { tmuxPaneID: process.env.TMUX_PANE } : {}) });
  target.projectPath = ctx.cwd;
  function send(client, value) {
    const line = JSON.stringify(value)+'\n';
    if (Buffer.byteLength(line) > LIMIT || client.writableLength > LIMIT) { client.destroy(); return; }
    client.write(line);
  }
  function publish(value) { for (const client of clients) send(client, value); }
  function event(state, reason, intervention) {
    currentEvent = { workEnd: 'pi', nativeID, timestamp: new Date().toISOString(), state, target,
      ...(reason ? { reason } : {}), ...(intervention ? { intervention } : {}) };
    publish({ event: currentEvent });
  }
  function snapshot(client) {
    // This is a fresh observation of current state, not a replay of history.
    // Rebase only this subscriber's occurrence, preserving native identity and
    // the original UI promise for existing subscribers.
    const observedAt = new Date().toISOString();
    const pending = [...records.values()].filter(r => r.status === 'pending');
    if (currentEvent) {
      const { intervention, ...state } = currentEvent;
      // Current work/request is refreshed; completed idle stops are history.
      send(client, { event: { ...state, timestamp: pending.length || state.state === 'running' ? observedAt : state.timestamp } });
    }
    for (const r of pending) send(client, { feedback: { ...r.feedback, stoppedAt: observedAt } });
  }
  function trim(map) { while (map.size > 64) map.delete(map.keys().next().value); }
  function identity(params, record) { return params.nativeID === nativeID && params.revision === record?.feedback.revision; }
  async function command(method, params) {
    const r = records.get(params.requestID);
    const result = { requestID: params.requestID, revision: params.revision, ...(params.submissionID ? { submissionID: params.submissionID } : {}) };
    if (method === 'feedback.check') return { ...result, valid: !closed && isActive() && identity(params, r) && r.status === 'pending' };
    const prior = receipts.get(params.submissionID);
    const signature = createHash('sha256').update(canonical(params)).digest('hex');
    if (method === 'feedback.result') return { ...result, status: prior && prior.identity === `${params.nativeID}/${params.requestID}/${params.revision}` ? prior.status : 'unknown' };
    if (method !== 'feedback.submit') throw Error('Unsupported bridge method');
    if (prior) return { ...result, status: prior.signature === signature ? prior.status : 'rejected' };
    if (!identity(params, r) || closed || !isActive()) return { ...result, status: 'expired' };
    if (r.status !== 'pending') return { ...result, status: r.status === 'accepted' ? 'expired' : r.status };
    if (typeof params.submissionID !== 'string' || !params.submissionID || params.submissionID.length > 1024) return { ...result, status: 'rejected' };
    if (r.custom) {
      let value;
      try { value = r.answer(params.answers); } catch { return {...result,status:'rejected'}; }
      // Only the original UI's resolved Promise proves delivery. Do not treat
      // invoking its done callback alone as an accepted answer.
      r.status = 'submitting';
      const receipt = {signature,status:'unknown',identity:`${params.nativeID}/${params.requestID}/${params.revision}`};
      receipts.set(params.submissionID,receipt);trim(receipts);
      r.onDelivered=delivered=>{
        if(canonical(delivered) === canonical(value)) {receipt.status='accepted';r.status='accepted';if(isActive())event('running',undefined,'userInput');}
        else r.status='unknown';
      };
      try {
        r.finish(value);
        let timer;
        const delivered = await Promise.race([r.finished, new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('Native UI did not settle')),2200);timer.unref();})]).finally(()=>clearTimeout(timer));
        if (canonical(delivered) !== canonical(value)) r.status='unknown';
      } catch { r.status = 'unknown'; }
      return {...result,status:receipt.status};
    }
    const a = params.answers?.answer; const selected = a?.selected ?? [];
    if (!a || Object.keys(params.answers).length !== 1 || !Array.isArray(selected) || selected.length > 1 || (a.text != null && typeof a.text !== 'string')) return { ...result, status: 'rejected' };
    const q = r.feedback.questions[0]; let value;
    if (q.allowsText) {
      if (selected.length || typeof a.text !== 'string' || !a.text.trim() || Buffer.byteLength(a.text) > 32768) return { ...result, status: 'rejected' };
      value = a.text;
    } else {
      if (a.text || selected.length !== 1 || !q.options.some(o => o.id === selected[0])) return { ...result, status: 'rejected' };
      value = r.kind === 'confirm' ? selected[0] === 'yes' : r.options[Number(selected[0])];
    }
    // Claim before aborting the native UI. Its cancellation cannot win the race.
    r.status = 'accepted'; r.controller.abort(); r.resolve(value);
    receipts.set(params.submissionID, { signature, status: 'accepted', identity: `${params.nativeID}/${params.requestID}/${params.revision}` }); trim(receipts);
    event('running', undefined, 'userInput');
    return { ...result, status: 'accepted' };
  }
  const server = createServer(client => {
    if (clients.size >= 4) { client.destroy(); return; }
    clients.add(client); client.unref(); let buffer = '';
    client.setEncoding('utf8');
    client.on('data', chunk => {
      buffer += chunk;
      if (Buffer.byteLength(buffer) > LIMIT) { client.destroy(); return; }
      let newline;
      while ((newline = buffer.indexOf('\n')) >= 0) {
        const line = buffer.slice(0, newline); buffer = buffer.slice(newline+1); let request;
        try {
          request = JSON.parse(line);
          if (request.token !== token) throw Error('Wrong instance');
          if (request.method === 'subscribe') { send(client, { id: request.id, result: {} }); snapshot(client); }
          else command(request.method, request.params || {}).then(result=>send(client,{id:request.id,result}),()=>send(client,{id:request.id,error:'Pi feedback request failed'}));
        } catch { send(client, { id: request?.id, error: 'Pi feedback request failed' }); }
      }
    });
    client.on('error', () => {}); client.on('close', () => clients.delete(client));
  });
  let listening = false;
  try {
    await new Promise((resolve, reject) => { server.once('error', reject); server.listen(socketPath, resolve); });
    listening = true; server.unref(); await chmod(socketPath, 0o600);
    await writeFile(marker, JSON.stringify({ version: 1, token, nativeID, processID: process.pid, socketPath }), { mode: 0o600, flag: 'wx' });
  } catch (error) {
    for (const client of clients) client.destroy(); server.close();
    if (listening) await unlink(socketPath).catch(() => {});
    await unlink(marker).catch(() => {});
    throw error;
  }
  const ui = ctx.ui;
  try { for (const kind of ['select', 'confirm', 'input']) {
    const original = ui[kind]; if (typeof original !== 'function' || original[WRAPPED]) continue;
    originals.set(kind, original);
    const wrapped = (title, body, opts) => {
      if(invokingOriginal)return original.call(ui,title,body,opts);
      const replaced=replacingDialog();
      if (closed || !isActive() || replaced || [...customRequests.values()].some(r=>r.variant === 'permissionGate') || typeof title !== 'string' || (kind === 'select' && (!Array.isArray(body) || !body.length || body.length > 64 || body.some(v => typeof v !== 'string'))) || (kind !== 'select' && body != null && typeof body !== 'string') || opts?.signal?.aborted) return callOriginal(original,[title,body,opts]);
      // Pi's editor/custom dialogs have no abortable native API; leave them alone.
      const requestID = randomUUID(); const stoppedAt = new Date().toISOString(); const revision = randomUUID();
      const options = kind === 'select' ? body.map((v, i) => ({ id: String(i), title: v, detail: '' })) : kind === 'confirm' ? [{ id: 'yes', title: '确认', detail: '执行上列原生请求' }, { id: 'no', title: '拒绝', detail: '' }] : [];
      const prompt = kind === 'select' ? title : [title, body].filter(Boolean).join('\n\n');
      const feedback = { workEnd: 'pi', nativeID, requestID, revision, stoppedAt,
        kind: kind === 'confirm' ? 'approval' : kind === 'input' ? 'shortReply' : 'questionnaire',
        title: kind === 'confirm' ? '确认' : kind === 'input' ? '回复' : '选择', detail: '',
        questions: [{ id: 'answer', prompt, options, required: true, multiple: false, allowsText: kind === 'input', defaults: [] }] };
      if (Buffer.byteLength(JSON.stringify(feedback)) > LIMIT || prompt.length > 1400 || prompt.split('\n').length > 14) return callOriginal(original,[title,body,opts]);
      const controller = new AbortController(); const abort = () => controller.abort();
      opts?.signal?.addEventListener('abort', abort, { once: true });
      let resolve; const promise = new Promise(r => { resolve = r; });
      const record = { kind, feedback, options: kind === 'select' ? [...body] : [], controller, resolve, status: 'pending' };
      records.set(requestID, record); trim(records);
      try {
        const native = callOriginal(original,[title,body,{ ...opts, signal: controller.signal }]);
        event('stopped', kind === 'confirm' ? 'approval' : 'question'); publish({ feedback });
        Promise.resolve(native).then(value => {
          record.uiClosed=true;
          if (record.status === 'pending') {
            record.status = value === undefined || kind === 'confirm' && value === false ? 'canceled' : 'externallyAnswered';
            if(isActive())event('running', undefined, record.status === 'externallyAnswered' ? 'userInput' : undefined);
          }
          record.resolve(value);
        }, () => { record.uiClosed=true;if (record.status === 'pending') { record.status = 'canceled';if(isActive())event('running'); }record.resolve(kind === 'confirm' ? false : undefined); });
      } catch (e) { records.delete(requestID); opts?.signal?.removeEventListener('abort', abort); throw e; }
      return promise.finally(() => { opts?.signal?.removeEventListener('abort', abort); record.feedback.questions = []; record.options = []; record.resolve = () => {}; });
    };
    wrapped[WRAPPED] = true; wrappers.set(kind, wrapped); ui[kind] = wrapped;
  }
    const original = ui.custom;
    if (typeof original === 'function' && !original[WRAPPED]) {
      originals.set('custom',original);
      const wrapped = (factory,options) => {
        if(invokingOriginal)return original.call(ui,factory,options);
        const candidates = [...customRequests.values()].filter(r=>matchesFactory(r,factory));
        if (replacingDialog() || closed || !isActive() || candidates.length !== 1) return callOriginal(original,[factory,options]);
        const descriptor = candidates[0];
        if(descriptor.variant !== 'permissionGate')customRequests.delete(descriptor.key);
        const form = descriptor.form;
        if (Buffer.byteLength(JSON.stringify(form)) > LIMIT || form.questions.reduce((n,q)=>n+q.prompt.length,0)>1400 || form.questions.reduce((n,q)=>n+q.prompt.split('\n').length,0)>14) return callOriginal(original,[factory,options]);
        const requestID=randomUUID(),revision=randomUUID(),stoppedAt=new Date().toISOString();
        const feedback={workEnd:'pi',nativeID,requestID,revision,stoppedAt,...form};
        let complete,fail;
        const finished=new Promise((resolve,reject)=>{complete=resolve;fail=reject;});finished.catch(()=>{});
        const record={feedback,status:'pending',custom:true,answer:descriptor.answer,finished,finish:undefined,resolve:()=>{},controller:{abort(){record.finish?.(descriptor.cancel);}}};
        records.set(requestID,record);trim(records);
        let native;
        try {
          native=callOriginal(original,[(tui,theme,kb,done)=>{
            let used=false;
            record.finish=value=>{if(used)return;used=true;done(value);};
            return factory(tui,theme,kb,record.finish);
          },options]);
        } catch(error){records.delete(requestID);fail(error);throw error;}
        const result=Promise.resolve(native).then(value=>{
          record.uiClosed=true;
          if(record.status === 'pending') {record.status=descriptor.answered(value)?'externallyAnswered':'canceled';if(isActive())event('running',undefined,record.status === 'externallyAnswered'?'userInput':undefined);}
          record.onDelivered?.(value);
          complete(value);return value;
        },error=>{record.uiClosed=true;if(record.status === 'pending'){record.status='canceled';if(isActive())event('running');}fail(error);throw error;});
        // The renderer must have created the original done callback. Unsupported
        // RPC custom UI resolves undefined and never becomes a Char request.
        if(typeof record.finish === 'function') {event('stopped',form.kind === 'approval'?'approval':'question');publish({feedback});}
        return result.finally(()=>{record.feedback.questions=[];record.answer=()=>{throw Error('Expired');};record.finish=undefined;record.finished=undefined;record.onDelivered=undefined;record.controller={abort(){}};});
      };
      wrapped[WRAPPED]=true;wrappers.set('custom',wrapped);ui.custom=wrapped;
    }
    if(typeof ui.editor === 'function' && !ui.editor[WRAPPED]) {
      const original=ui.editor;originals.set('editor',original);
      const wrapped=(...args)=>{if(!invokingOriginal)replacingDialog();return callOriginal(original,args);};
      wrapped[WRAPPED]=true;wrappers.set('editor',wrapped);ui.editor=wrapped;
    }
  } catch (error) {
    for (const [kind, wrapped] of wrappers) if (ui[kind] === wrapped) { try { ui[kind] = originals.get(kind); } catch {} }
    for (const client of clients) client.destroy(); server.close();
    await Promise.all([unlink(marker).catch(() => {}), unlink(socketPath).catch(() => {})]);
    throw error;
  }
  return { event,
    pendingReason(){const pending=[...records.values()].filter(r=>r.status === 'pending' && !r.uiClosed);return pending.length === 1 ? (pending[0].feedback.kind === 'approval' ? 'approval' : 'question') : undefined;},
    toolStarted(value){const request=toolRequest(value);if(request && customRequests.size<16)customRequests.set(request.key,request);},
    toolEnded(value){customRequests.delete('tool:'+value.toolCallId);},
    guardOpened(value){const request=guardRequest(value,ctx.cwd);if(request && customRequests.size<16)customRequests.set(request.key,request);},
    guardClosed(value){customRequests.delete('guard:'+value?.prompt?.id);},
    resetCustomRequests(){customRequests.clear();},
    async close() {
    closed = true;
    for (const [kind, wrapped] of wrappers) if (ui[kind] === wrapped) ui[kind] = originals.get(kind);
    for (const r of records.values()) if (r.status === 'pending') { r.status = 'canceled'; r.controller.abort(); r.resolve(r.kind === 'confirm' ? false : undefined); }
    for (const client of clients) client.end(); server.close(); records.clear(); receipts.clear();customRequests.clear();
    await Promise.all([unlink(marker).catch(() => {}), unlink(socketPath).catch(() => {})]);
  } };
}
