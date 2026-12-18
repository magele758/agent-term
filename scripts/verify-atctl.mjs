#!/usr/bin/env node
// Headless stand-in for the atctl shims: same approval contract as WindowControlPlane.
// Window A's approval.respond must not write window B's .res. Pane status is not a fake idle.

import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, existsSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

let failed = 0;
function check(name, ok, detail = '') {
  if (ok) console.log(`PASS ${name}`);
  else {
    failed += 1;
    console.log(`FAIL ${name} ${detail}`);
  }
}

const PREVIEW = 80;
function preview(command) {
  const flat = String(command).replaceAll('\n', ' ');
  return flat.length <= PREVIEW ? flat : flat.slice(0, PREVIEW);
}

function plane() {
  const states = new Map();
  return {
    begin(token, askDir) {
      const state = states.get(token) ?? { running: false, askDir: null, asks: [] };
      state.askDir = askDir;
      state.running = true;
      states.set(token, state);
    },
    setRunning(token, running) {
      const state = states.get(token) ?? { running: false, askDir: null, asks: [] };
      state.running = running;
      states.set(token, state);
    },
    noteAsk(token, id, command) {
      const state = states.get(token) ?? { running: false, askDir: null, asks: [] };
      if (state.asks.some((ask) => ask.id === id)) return false;
      state.asks.push({ id, command });
      states.set(token, state);
      return true;
    },
    phase(token) {
      const state = states.get(token);
      if (!state) return 'idle';
      if (state.asks.length) return 'waiting_approval';
      return state.running ? 'working' : 'idle';
    },
    pending(token) {
      return (states.get(token)?.asks ?? []).map((ask) => ({ id: ask.id, command_preview: preview(ask.command) }));
    },
    respond(token, id, allow) {
      const state = states.get(token);
      if (!state?.askDir) return false;
      const index = state.asks.findIndex((ask) => ask.id === id);
      if (index < 0) return false;
      state.asks.splice(index, 1);
      const file = join(state.askDir, `${id}.res`);
      writeFileSync(file, allow ? 'allow' : 'deny');
      return true;
    },
  };
}

function layout(control, tokens) {
  return {
    spaces: [{
      tabs: tokens.map((token, i) => ({
        terminals: [{ pane: `p${i}`, status: control.phase(token) }],
      })),
    }],
  };
}

function approvalRespond(control, focus, payload) {
  if (typeof payload?.id !== 'string' || !payload.id) return { ok: false, error: 'id required' };
  if (typeof payload.allow !== 'boolean') return { ok: false, error: 'allow required' };
  if (!control.respond(focus, payload.id, payload.allow)) return { ok: false, error: 'no such approval' };
  return { ok: true, data: { id: payload.id, allow: payload.allow } };
}

const root = mkdtempSync(join(tmpdir(), 'atctl-shim-'));
const dirA = join(root, 'a');
const dirB = join(root, 'b');
mkdirSync(dirA);
mkdirSync(dirB);
try {
  const control = plane();
  const windowA = 'A';
  const windowB = 'B';
  control.begin(windowA, dirA);
  control.begin(windowB, dirB);
  check('working before ask', control.phase(windowA) === 'working');
  const long = `${'rm -rf '.repeat(20)}\ncurl`;
  check('noted both windows', control.noteAsk(windowA, 'same', long) && control.noteAsk(windowB, 'same', 'echo b'));
  const shown = layout(control, [windowA, windowB]);
  const statuses = shown.spaces[0].tabs.map((tab) => tab.terminals[0].status);
  check('layout waiting_approval', statuses.join() === 'waiting_approval,waiting_approval', statuses.join());
  const pending = control.pending(windowA);
  check('pending preview truncated', pending.length === 1 && pending[0].command_preview.length === PREVIEW && !pending[0].command_preview.includes('\n'));

  let focus = windowA;
  const allowed = approvalRespond(control, focus, { id: 'same', allow: true });
  check('approval.respond allow', allowed.ok === true && allowed.data.allow === true);
  check('window A res is allow', existsSync(join(dirA, 'same.res')) && readFileSync(join(dirA, 'same.res'), 'utf8') === 'allow');
  check('window B res untouched', existsSync(join(dirB, 'same.res')) === false);
  check('A working B still waiting', control.phase(windowA) === 'working' && control.phase(windowB) === 'waiting_approval');

  focus = windowB;
  const denied = approvalRespond(control, focus, { id: 'same', allow: false });
  check('approval.respond deny', denied.ok === true && denied.data.allow === false);
  check('window B res is deny', readFileSync(join(dirB, 'same.res'), 'utf8') === 'deny');
  check('window A res unchanged', readFileSync(join(dirA, 'same.res'), 'utf8') === 'allow');
  focus = windowA;
  const missing = approvalRespond(control, focus, { id: 'same', allow: true });
  check('other window id is not found', missing.ok === false && missing.error === 'no such approval');
  check('idle when the run ends', (control.setRunning(windowB, false), control.phase(windowB) === 'idle'));
} finally {
  rmSync(root, { recursive: true, force: true });
}

console.log(failed === 0 ? 'ALL PASS' : `FAILED ${failed}`);
process.exit(failed === 0 ? 0 : 1);
