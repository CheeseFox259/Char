// Events only. No timer, polling, navigation change, or automatic theme switch.
let hovering = false;
let lastClickAt = 0;
let clickCombo = 0;
const states = new Map();

function onEvent(event) {
  if (event.name === 'select' || event.name === 'theme') {
    states.clear();
    hovering = false;
    clickCombo = 0;
    return [];
  }
  if (event.name === 'hoverEnter') {
    if (hovering) return [];
    hovering = true;
    return [{ type: 'playClip', value: 'focus' }];
  }
  if (event.name === 'hoverLeave') {
    if (!hovering) return [];
    hovering = false;
    return [{ type: 'playClip', value: 'idle' }];
  }
  // Rapid multi-poke Easter egg: double/triple-tapping Phoebe wakes the "菲比啾比" Q-dango bounce!
  // Single taps stay untouched so normal returnHome / press feedback feels crisp in daily work.
  if (event.name === 'click' && event.state === 'pet') {
    const now = Date.now();
    clickCombo = (now - lastClickAt <= 900) ? (clickCombo + 1) : 1;
    lastClickAt = now;
    if (clickCombo >= 2) {
      clickCombo = 0;
      return [{ type: 'playClip', value: 'chupi' }];
    }
    return [];
  }
  if (event.name === 'attentionEscalated') {
    if (event.state === 'question' || event.state === 'approval') {
      return [{ type: 'playClip', value: 'sparkle' }];
    }
    if (event.state === 'failure' || event.state === 'rateLimit' || event.state === 'contextExhausted') {
      return [{ type: 'playClip', value: 'concern' }];
    }
    return [];
  }
  if (event.name !== 'attention') return [];
  const key = event.workEnd || 'unknown';
  if (states.get(key) === event.state) return [];
  // Bounded memory for dynamic client identifiers.
  if (states.size >= 128 && !states.has(key)) {
    states.delete(states.keys().next().value);
  }
  states.set(key, event.state);
  const clip = {
    question: 'curious',
    approval: 'curious',
    failure: 'concern',
    rateLimit: 'concern',
    contextExhausted: 'concern',
    turnEnded: 'celebrate'
  }[event.state];
  return clip ? [{ type: 'playClip', value: clip }] : [];
}
