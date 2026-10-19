import { createFeedbackBridge } from './feedback-bridge.mjs';
import { dirname, join } from 'node:path';
import { observation, appendObservation, terminalTarget } from './event-writer.mjs';

/** Pi lifecycle observer and bridge for active native UI requests (tested with 1.1.0). */
export function createCharExtension({ eventsFile, feedbackDirectory = join(dirname(eventsFile), 'pi-feedback') }) {
  return function charObserver(pi) {
    let active = false;
    let bridge;
    let finalReason = 'unclassified';
    let warned = false;
    pi.on('tool_execution_start',(event)=>bridge?.toolStarted(event));
    pi.on('tool_execution_end',(event)=>bridge?.toolEnded(event));
    pi.events?.on('guardrails:prompt:opened',value=>bridge?.guardOpened(value));
    pi.events?.on('guardrails:prompt:closed',value=>bridge?.guardClosed(value));
    async function emit(ctx, event, reason) {
      const sessionID = ctx.sessionManager.getSessionId();
      if (!sessionID) return;
      const target = terminalTarget({ bundleIdentifier: 'dev.warp.Warp-Stable', processID: process.pid,
        ...(ctx.sessionManager.getSessionFile() ? { sourcePath: ctx.sessionManager.getSessionFile() } : {}),
        ...(process.env.TMUX_PANE ? { tmuxPaneID: process.env.TMUX_PANE } : {}),
      });
      const kind = event === 'settled' ? reason : event;
      bridge?.event(event === 'settled' || event === 'question' || event === 'approval' ? 'stopped' : event === 'closed' ? 'closed' : 'running', event === 'settled' ? reason : ['question', 'approval'].includes(event) ? event : undefined);
      try {
        appendObservation(eventsFile, observation('pi', sessionID, target, Date.now(), kind));
      } catch {
        // Pi owns terminal rendering. Raw stdout/stderr writes corrupt its TUI,
        // and shutdown/reload must not leave a notification after it is torn down.
        if (!warned && ctx.hasUI && event !== 'closed') {
          ctx.ui.notify('Char: Pi observation unavailable. Check the Char event-file permissions.', 'warning');
          warned = true;
        }
      }
    }
    pi.on('session_start', async (_event, ctx) => {
      await bridge?.close(); bridge = undefined;
      if (ctx.hasUI) {
        try { bridge = await createFeedbackBridge(ctx, feedbackDirectory, () => active); }
        catch { /* Observation remains available; original Pi UI stays usable. */ }
      }
    });
    pi.on('input', (event, ctx) => {
      if (event.source === 'interactive') bridge?.event('running', undefined, 'userInput');
    });
    pi.on('agent_start', async (_event, ctx) => {
      bridge?.resetCustomRequests();
      active = true;
      finalReason = 'unclassified';
      await emit(ctx, 'running');
    });
    pi.on('message_end', event => {
      if (event.message.role !== 'assistant') return;
      // Tool failures and transient provider errors do not create a stop on their own.
      switch (event.message.stopReason) {
        case 'stop': case 'toolUse': finalReason = 'turnEnded'; break;
        case 'error': finalReason = 'failure'; break;
        default: finalReason = 'unclassified';
      }
    });
    pi.on('agent_settled', async (_event, ctx) => {
      if (!active) return;
      active = false;
      bridge?.resetCustomRequests();
      await emit(ctx, 'settled', finalReason);
    });
    pi.on('ui_prompt_start', async (_event, ctx) => {
      if (active) await emit(ctx, bridge?.pendingReason() ?? (_event.kind === 'confirm' ? 'approval' : 'question'));
    });
    pi.on('ui_prompt_end', async (_event, ctx) => {
      if (active) await emit(ctx, 'running');
    });
    pi.on('session_shutdown', async (_event, ctx) => {
      active = false;
      await emit(ctx, 'closed');
      await bridge?.close(); bridge = undefined;
    });
  };
}
