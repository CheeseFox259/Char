/**
 * Official zero-dependency single-file Node ESM SDK for Char Integration Plugins (.charintegration).
 *
 * Provides:
 * - JSONL v1 protocol server (`serveAdapter`, `emitEvent`, `emitFeedback`)
 * - In-process UNIX socket Magic Bubble feedback bridge (`createInProcessFeedbackBridge`)
 * - Warp / tmux terminal target extraction (`warpTerminalTarget`)
 */
import { createInterface } from 'node:readline';
import { createServer } from 'node:net';
import { createHash, randomUUID } from 'node:crypto';
import { chmodSync, lstatSync, mkdirSync, unlinkSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const FRAME_LIMIT = 256 * 1024;
const WARP_HEX = /^[0-9a-fA-F]{32}$/;

export function canonicalJSON(value) {
  if (Array.isArray(value)) return '[' + value.map(canonicalJSON).join(',') + ']';
  if (value && typeof value === 'object') {
    return '{' + Object.keys(value).sort().map(k => JSON.stringify(k) + ':' + canonicalJSON(value[k])).join(',') + '}';
  }
  return JSON.stringify(value);
}

export function warpTerminalTarget(cwd, env = process.env) {
  const target = { terminalIdentityObserved: true };
  if (typeof cwd === 'string' && cwd) target.projectPath = cwd;
  if (env.TMUX_PANE) target.tmuxPaneID = env.TMUX_PANE;
  const uuid = env.WARP_TERMINAL_SESSION_UUID || '';
  const focus = env.WARP_FOCUS_URL || '';
  if (env.TERM_PROGRAM === 'WarpTerminal' && WARP_HEX.test(uuid)) {
    if (focus === `warposs://session/${uuid}`) target.bundleIdentifier = 'dev.warp.WarpOss';
    else if (focus === `warp://session/${uuid}`) target.bundleIdentifier = 'dev.warp.Warp-Stable';
    if (target.bundleIdentifier && !env.TMUX && !env.TMUX_PANE) {
      target.terminalSessionUUID = uuid.toLowerCase();
    }
  }
  return target;
}

export function writeProtocolFrame(payload) {
  const line = JSON.stringify({ ...payload, version: 1 }) + '\n';
  if (Buffer.byteLength(line) > 1024 * 1024) throw new Error('Adapter frame exceeds 1 MiB');
  process.stdout.write(line);
}

export function emitEvent(event) {
  writeProtocolFrame({ event });
}

export function emitFeedback(feedback) {
  writeProtocolFrame({ feedback });
}

export function serveAdapter(handle, { onClose = () => {}, errorMessage = 'Adapter request failed' } = {}) {
  let closed = false;
  const finish = () => {
    if (closed) return;
    closed = true;
    try { onClose(); } catch {}
  };
  process.on('SIGTERM', () => {
    finish();
    process.exit(0);
  });

  const rl = createInterface({ input: process.stdin, crlfDelay: Infinity });
  rl.on('line', async (line) => {
    if (Buffer.byteLength(line) > 1024 * 1024) {
      finish();
      process.exit(1);
    }
    let req;
    try {
      req = JSON.parse(line);
    } catch {
      return;
    }
    if (!req || typeof req !== 'object') return;
    const budgetMs = ['install', 'update', 'uninstall'].includes(req.method) ? 14500 : 2700;
    const deadline = Date.now() + budgetMs;
    try {
      if (req.version !== 1) throw new Error('Unsupported protocol version');
      const result = await handle(req.method, req.params || {}, deadline);
      writeProtocolFrame({ id: req.id, result: result ?? {} });
    } catch {
      try { writeProtocolFrame({ id: req.id ?? '', error: errorMessage }); } catch {}
    }
  });
  rl.on('close', () => {
    finish();
  });
}

function ensurePrivateDir(dirPath) {
  mkdirSync(dirPath, { recursive: true, mode: 0o700 });
  const info = lstatSync(dirPath);
  if (!info.isDirectory() || info.isSymbolicLink() || info.uid !== process.getuid() || (info.mode & 0o077)) {
    throw new Error('Private directory with 0700 permissions required');
  }
}

export function createInProcessFeedbackBridge({ workEnd, bundleIdentifier, feedbackDirectory, socketPrefix = 'char-bridge' }) {
  ensurePrivateDir(feedbackDirectory);
  const socketDir = `/tmp/${socketPrefix}-${process.getuid()}`;
  ensurePrivateDir(socketDir);
  const token = randomUUID();
  const socketPath = join(socketDir, `${process.pid}-${token.slice(0, 16)}.sock`);
  const markerPath = join(feedbackDirectory, `${process.pid}-${token}.sock.json`);
  const clients = new Set();
  const records = new Map();
  const receipts = new Map();
  let closed = false;

  const trim = (map, limit = 64) => {
    while (map.size > limit) map.delete(map.keys().next().value);
  };

  const send = (client, value) => {
    const line = JSON.stringify(value) + '\n';
    if (Buffer.byteLength(line) > FRAME_LIMIT || client.writableLength > FRAME_LIMIT) {
      client.destroy();
      return;
    }
    client.write(line);
  };

  const publish = (value) => {
    for (const client of clients) send(client, value);
  };

  const publishEvent = (nativeID, state, timeMs = Date.now(), reason, intervention) => {
    const timestamp = new Date(timeMs).toISOString();
    publish({
      event: {
        workEnd,
        nativeID,
        timestamp,
        state,
        target: { bundleIdentifier },
        ...(reason ? { reason } : {}),
        ...(intervention ? { intervention } : {}),
      },
    });
    return timestamp;
  };

  async function command(method, params) {
    const r = records.get(params.requestID);
    const base = {
      requestID: params.requestID,
      revision: params.revision,
      ...(params.submissionID ? { submissionID: params.submissionID } : {}),
    };
    const matches = Boolean(r && params.nativeID === r.nativeID && params.revision === r.feedback.revision);
    if (method === 'feedback.handoff') return {};
    if (method === 'feedback.check') {
      return { ...base, valid: !closed && matches && r.status === 'pending' && r.isLive() };
    }
    const identity = `${params.nativeID}/${params.requestID}/${params.revision}`;
    const signature = createHash('sha256').update(canonicalJSON(params)).digest('hex');
    const prior = receipts.get(params.submissionID);
    if (method === 'feedback.result') {
      return { ...base, status: prior && prior.identity === identity ? prior.status : 'unknown' };
    }
    if (method !== 'feedback.submit') throw new Error('Unsupported feedback method');
    if (typeof params.submissionID !== 'string' || !params.submissionID || params.submissionID.length > 1024) {
      return { ...base, status: 'rejected' };
    }
    if (prior) return { ...base, status: prior.signature === signature ? prior.status : 'rejected' };
    if (closed || !matches || !r.isLive()) return { ...base, status: 'expired' };
    if (r.status !== 'pending') return { ...base, status: r.status === 'accepted' ? 'expired' : r.status };

    let prepared;
    try {
      prepared = r.prepareAnswer(params.answers || {});
    } catch {
      return { ...base, status: 'rejected' };
    }
    r.status = 'submitting';
    const receipt = { identity, signature, status: 'unknown' };
    receipts.set(params.submissionID, receipt);
    trim(receipts);
    try {
      const status = await r.deliver(prepared);
      receipt.status = status;
      r.status = status;
      if (status === 'accepted') publishEvent(r.nativeID, 'running', Date.now(), undefined, 'userInput');
    } catch {
      receipt.status = 'unknown';
      r.status = 'unknown';
    }
    return { ...base, status: receipt.status };
  }

  const server = createServer((client) => {
    if (clients.size >= 4) { client.destroy(); return; }
    clients.add(client);
    client.unref();
    let buffer = '';
    client.setEncoding('utf8');
    client.on('data', (chunk) => {
      buffer += chunk;
      if (Buffer.byteLength(buffer) > FRAME_LIMIT) { client.destroy(); return; }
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
          } else {
            command(req.method, req.params || {}).then(
              (result) => send(client, { id: req.id, result }),
              () => send(client, { id: req.id, error: 'Bridge command failed' }),
            );
          }
        } catch {
          send(client, { id: req?.id, error: 'Bridge command failed' });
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
      writeFileSync(markerPath, JSON.stringify({ version: 1, token, processID: process.pid, socketPath }), { mode: 0o600, flag: 'wx' });
    } catch {
      close();
    }
  });
  server.unref();

  function close() {
    if (closed) return;
    closed = true;
    for (const r of records.values()) if (r.status === 'pending') r.status = 'canceled';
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
      trim(records);
      publish({ feedback: record.feedback });
    },
    close,
  };
}
