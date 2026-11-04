import { mkdtempSync, mkdirSync, writeFileSync, symlinkSync, rmSync, readdirSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const { insideWorkspace, runShell } = await import(join(root, 'agent/run.mjs'));

let failed = 0;
function check(name, ok, detail = '') {
  if (ok) console.log(`PASS ${name}`);
  else {
    failed += 1;
    console.log(`FAIL ${name} ${detail}`);
  }
}

const ws = mkdtempSync(join(tmpdir(), 'agent-term-ws-'));
const sibling = `${ws}-secret`;
mkdirSync(sibling);
writeFileSync(join(sibling, 'secret.txt'), 'no');
writeFileSync(join(ws, 'ok.txt'), 'yes');
mkdirSync(join(ws, 'sub'));
symlinkSync(sibling, join(ws, 'link'));
symlinkSync(join(sibling, 'secret.txt'), join(ws, 'out.txt'));

check('inside file', insideWorkspace(ws, 'ok.txt') === true);
check('inside dir', insideWorkspace(ws, 'sub') === true);
check('missing leaf stays inside', insideWorkspace(ws, 'sub/new.txt') === true);
check('sibling prefix', insideWorkspace(ws, sibling + '/secret.txt') === false);
check('parent walk', insideWorkspace(ws, '../' + sibling.split('/').pop() + '/secret.txt') === false);
check('dir symlink', insideWorkspace(ws, 'link/secret.txt') === false);
check('file symlink', insideWorkspace(ws, 'out.txt') === false);

const gate = join(root, '.build-direct/headless/gate');
process.env.AGENT_GATE = gate;
delete process.env.AGENT_ASK_DIR;
let denied = await runShell('printf hi');
check('ask without approver', denied.ok === false && denied.content === 'ask: no approver', JSON.stringify(denied));

process.env.AGENT_GATE = join(root, 'no-such-gate');
let missing = await runShell('printf hi');
check('missing gate', missing.ok === false && missing.content === 'gate missing', JSON.stringify(missing));

process.env.AGENT_GATE = gate;
let empty = await runShell('   ');
check('empty denied', empty.ok === false && String(empty.content).includes('empty'), JSON.stringify(empty));

const ask = mkdtempSync(join(tmpdir(), 'agent-term-ask-'));
process.env.AGENT_ASK_DIR = ask;
const timer = setInterval(() => {
  for (const name of readdirSync(ask)) {
    if (!name.endsWith('.req')) continue;
    writeFileSync(join(ask, name.slice(0, -4) + '.res'), 'allow');
  }
}, 20);
let allowed = await runShell('printf hi');
clearInterval(timer);
check('allow runs', allowed.ok === true && allowed.content.includes('hi'), JSON.stringify(allowed));

rmSync(ws, { recursive: true, force: true });
rmSync(sibling, { recursive: true, force: true });
rmSync(ask, { recursive: true, force: true });
process.exit(failed === 0 ? 0 : 1);
