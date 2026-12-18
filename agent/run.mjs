// Runs @ppeng/agent-loop at the max preset. One prompt in, the reply on stdout.
// The loop package is loaded only when a turn actually starts, so tests can import
// the gate, fence, and seatbelt helpers on a machine that has no ppeng-agent-core.
const core = process.env.AGENT_CORE ?? new URL('../../ppeng-agent-core/packages/agent-loop/dist/', import.meta.url).pathname;
let loopApi;
async function loadLoop() {
  if (loopApi) return loopApi;
  const main = await import(core + 'index.js');
  const mini = await import(core + 'mini.js');
  loopApi = {
    createAssembledLoop: main.createAssembledLoop,
    OpenAiChatAdapter: main.OpenAiChatAdapter,
    createDefaultMemoryStore: mini.createDefaultMemoryStore,
    DEFAULT_EMBED_AGENT: mini.DEFAULT_EMBED_AGENT,
  };
  return loopApi;
}
import { readFileSync, readdirSync, statSync, existsSync, realpathSync, writeFileSync, renameSync, unlinkSync } from 'node:fs';
import { join, resolve, relative, isAbsolute, dirname, basename } from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { homedir, tmpdir } from 'node:os';

const [baseUrl, model, prompt, root] = process.argv.slice(2);

const repoRoot = fileURLToPath(new URL('..', import.meta.url));

// ponytail: offline stand-in so the wiring can be checked without a provider. Never selected by the app.
class EchoModel {
  name = 'echo';
  async runTurn(input) {
    const messages = input.messages ?? [];
    const hasTool = messages.some((m) => m.role === 'tool');
    const last = [...messages].reverse().find((m) => m.role === 'user');
    const ask = last?.parts?.map((p) => p.text ?? '').join('') ?? '';
    const canSpawn = input.tools?.some((t) => t.name === 'spawn_agent');
    const willSpawn = !hasTool && canSpawn && (ask === 'parallel-sleep' || (!ask.startsWith('SUB:') && !ask.startsWith('SLEEP:')));
    process.stderr.write('KEYS ' + Object.keys(input).join(',') + '\n');
    // Name the tool once, on the dispatch turn. A later turn must not.
    if (!hasTool) {
      process.stderr.write('MSG ' + JSON.stringify(messages.slice(-2)) + (willSpawn ? ' spawn_agent' : '') + '\n');
    }
    if (hasTool) {
      return { assistantParts: [{ type: 'text', text: 'done:' + ask }], stopReason: 'end' };
    }
    if (willSpawn && ask === 'parallel-sleep') {
      return {
        assistantParts: [{
          type: 'tool_call',
          id: 'c1',
          name: 'spawn_agent',
          input: { tasks: ['SLEEP:400:a', 'SLEEP:200:b'] },
        }],
        stopReason: 'tool_use',
      };
    }
    if (willSpawn) {
      return {
        assistantParts: [{ type: 'tool_call', id: 'c1', name: 'spawn_agent', input: { task: 'SUB:' + ask } }],
        stopReason: 'tool_use',
      };
    }
    return { assistantParts: [{ type: 'text', text: 'done:' + ask }], stopReason: 'end' };
  }
}
const apiKey = process.env.AGENT_API_KEY ?? '';
const isCli = resolve(process.argv[1] ?? '') === fileURLToPath(import.meta.url);
if (isCli && (!baseUrl || !model || !prompt)) {
  console.error('usage: run.mjs <baseUrl> <model> <prompt> [root]');
  process.exit(2);
}
const dir = resolve(root || process.cwd());

const text = (s) => ({ ok: true, content: String(s).slice(0, 8000) });

const TOOL_OUTPUT_LIMIT = 8000;
const FENCE_OPEN = '[UNTRUSTED_TOOL_OUTPUT]\n';
const FENCE_CLOSE = '\n[/UNTRUSTED_TOOL_OUTPUT]';

// OSC (ESC ] ... BEL|ST), CSI (ESC [ params letter), then any leftover ESC/BEL.
export function stripTerminalControls(input) {
  return String(input ?? '')
    .replace(/\u001b\][\s\S]*?(?:\u0007|\u001b\\)/g, '')
    .replace(/\u001b\[[0-9;?]*[a-zA-Z]/g, '')
    .replace(/[\u001b\u0007]/g, '');
}

export function fenceUntrusted(input, limit = TOOL_OUTPUT_LIMIT) {
  const clean = stripTerminalControls(input);
  const budget = Math.max(0, limit - FENCE_OPEN.length - FENCE_CLOSE.length);
  return FENCE_OPEN + clean.slice(0, budget) + FENCE_CLOSE;
}

function modelText(body, ok = true) {
  return { ok, content: fenceUntrusted(body) };
}

// Lexical `startsWith(root)` treats `/repo-other` as inside `/repo`.
// Follow the deepest existing ancestor so a symlink cannot walk out either.
export function insideWorkspace(root, candidate) {
  let base;
  try { base = realpathSync(resolve(root)); } catch { return false; }
  const lexical = resolve(base, String(candidate ?? '.'));
  const relLex = relative(base, lexical);
  if (relLex !== '' && (relLex.startsWith('..') || isAbsolute(relLex))) return false;
  const missing = [];
  let cursor = lexical;
  while (!existsSync(cursor)) {
    const parent = dirname(cursor);
    if (parent === cursor) return false;
    missing.push(basename(cursor));
    cursor = parent;
  }
  let real;
  try { real = realpathSync(cursor); } catch { return false; }
  const full = missing.reduceRight((acc, name) => join(acc, name), real);
  const rel = relative(base, full);
  return rel === '' || (!rel.startsWith('..') && !isAbsolute(rel));
}

const readTool = {
  name: 'read_file',
  description: 'Read a text file under the workspace',
  inputSchema: { type: 'object', properties: { path: { type: 'string' } }, required: ['path'] },
  approvalMode: 'never',
  sideEffectLevel: 'none',
  execute: async (_ctx, args) => readWorkspaceFile(dir, args.path),
};

export function readWorkspaceFile(root, rawPath) {
  const raw = String(rawPath ?? '');
  if (!insideWorkspace(root, raw)) return { ok: false, content: 'outside workspace' };
  try {
    return modelText(readFileSync(resolve(root, raw), 'utf8'));
  } catch (e) {
    return { ok: false, content: String(e?.message ?? e).slice(0, TOOL_OUTPUT_LIMIT) };
  }
}
const listTool = {
  name: 'list_dir',
  description: 'List a directory under the workspace',
  inputSchema: { type: 'object', properties: { path: { type: 'string' } } },
  approvalMode: 'never',
  sideEffectLevel: 'none',
  execute: async (_ctx, args) => {
    const raw = String(args.path ?? '.');
    if (!insideWorkspace(dir, raw)) return { ok: false, content: 'outside workspace' };
    const p = resolve(dir, raw);
    return text(readdirSync(p).map((n) => {
      const s = statSync(join(p, n));
      return `${s.isDirectory() ? 'd' : 'f'} ${n}`;
    }).join('\n'));
  },
};

function gateBin() {
  return process.env.AGENT_GATE || join(repoRoot, '.build-direct/headless/gate');
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function waitAsk(askLine) {
  const askDir = process.env.AGENT_ASK_DIR;
  if (!askDir) return { ok: false, content: 'ask: no approver' };
  const id = randomUUID();
  const req = join(askDir, `${id}.req`);
  try {
    writeFileSync(req + '.tmp', askLine);
    renameSync(req + '.tmp', req);
  } catch (e) {
    return { ok: false, content: String(e?.message ?? e) };
  }
  const resPath = join(askDir, `${id}.res`);
  for (;;) {
    if (existsSync(resPath)) {
      let body = '';
      try { body = readFileSync(resPath, 'utf8'); } catch { return { ok: false, content: 'denied' }; }
      if (body === 'allow') return { ok: true };
      return { ok: false, content: body === 'deny' ? 'deny' : (body || 'denied') };
    }
    await sleep(100);
  }
}

function quoteSeatbelt(path) {
  return `"${String(path).replace(/(["\\])/g, '\\$1')}"`;
}

export function seatbeltProfile({ workspace, home, tmps }) {
  const secretDirs = ['.ssh', '.aws', '.gnupg', '.config/gh'].map((rel) => `${home}/${rel}`);
  const writes = [...new Set([workspace, '/tmp', '/private/tmp', ...(tmps ?? [])].filter(Boolean))];
  const denyRead = (p) => `(deny file-read* (subpath ${quoteSeatbelt(p)}))`;
  const netrc = `(deny file-read* (literal ${quoteSeatbelt(`${home}/.netrc`)}))`;
  return [
    '(version 1)',
    '(deny default)',
    ...secretDirs.map(denyRead),
    netrc,
    '(allow process-exec)',
    '(allow process-fork)',
    '(allow signal)',
    '(allow sysctl-read)',
    '(allow mach-lookup)',
    '(allow ipc-posix-shm)',
    '(allow system-socket)',
    '(allow file-ioctl)',
    '(allow file-read*)',
    ...secretDirs.map(denyRead),
    netrc,
    ...writes.map((p) => `(allow file-write* (subpath ${quoteSeatbelt(p)}))`),
    '(deny network-outbound)',
    '',
  ].join('\n');
}

function workspaceWriteRoot() {
  const raw = process.env.AGENT_WORKSPACE_DIR || dir;
  try { return realpathSync(raw); } catch { return resolve(raw); }
}

function tempWriteRoots() {
  const roots = [];
  const t = process.env.TMPDIR || tmpdir();
  if (t) roots.push(t);
  try { roots.push(realpathSync(t)); } catch { /* keep the lexical path */ }
  return roots;
}

function execShell(command) {
  return new Promise((resolvePromise) => {
    const env = { ...process.env };
    for (const k of ['AGENT_API_KEY', 'AGENT_ASK_DIR', 'AGENT_GATE', 'AGENT_CORE']) delete env[k];
    const workspace = workspaceWriteRoot();
    env.AGENT_WORKSPACE_DIR = workspace;
    let profilePath = '';
    const cleanup = () => {
      if (!profilePath) return;
      try { unlinkSync(profilePath); } catch { /* already gone */ }
      profilePath = '';
    };
    let bin = '/bin/zsh';
    let args = ['-c', command];
    if (process.platform === 'darwin') {
      profilePath = join(tmpdir(), `agent-term-seatbelt-${randomUUID()}.sb`);
      try {
        writeFileSync(profilePath, seatbeltProfile({
          workspace,
          home: homedir(),
          tmps: tempWriteRoots(),
        }), { mode: 0o600 });
      } catch (e) {
        cleanup();
        resolvePromise(modelText(String(e?.message ?? e), false));
        return;
      }
      bin = '/usr/bin/sandbox-exec';
      args = ['-f', profilePath, '/bin/zsh', '-c', command];
    }
    const child = spawn(bin, args, { cwd: workspace, env, detached: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    let settled = false;
    const finish = (result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      cleanup();
      resolvePromise(modelText(result.content, result.ok));
    };
    const take = (chunk) => { out += chunk.toString(); };
    child.stdout.on('data', take);
    child.stderr.on('data', take);
    const timer = setTimeout(() => {
      try { process.kill(-child.pid, 'SIGKILL'); } catch { child.kill('SIGKILL'); }
      const partial = out.slice(0, 7980);
      finish({ ok: false, content: `${partial}${partial ? '\n' : ''}timed out` });
    }, 120_000);
    child.on('error', (e) => finish({ ok: false, content: String(e?.message ?? e) }));
    child.on('close', (code) => {
      if (code === 0) finish({ ok: true, content: out });
      else finish({ ok: false, content: out || `exit ${code}` });
    });
  });
}

async function runShell(command) {
  const bin = gateBin();
  if (!existsSync(bin)) return { ok: false, content: 'gate missing' };
  const checked = spawnSync(bin, ['check'], { input: command, encoding: 'utf8' });
  if (checked.error || checked.status !== 0) {
    const reason = `${checked.stdout ?? ''}${checked.stderr ?? ''}${checked.error?.message ?? ''}`.trim();
    return { ok: false, content: reason || 'gate failed' };
  }
  const line = String(checked.stdout ?? '').split('\n')[0] ?? '';
  if (line === 'allow') return execShell(command);
  if (line.startsWith('deny\t')) return { ok: false, content: line.slice(5) || 'deny' };
  if (line.startsWith('ask\t')) {
    const verdict = await waitAsk(line.slice(4));
    if (!verdict.ok) return verdict;
    return execShell(command);
  }
  return { ok: false, content: line || 'unparsed' };
}

export const shellTool = {
  name: 'run_shell',
  description: 'Run a shell command in the workspace after Gate check. deny is refused; ask waits for approval.',
  inputSchema: { type: 'object', properties: { command: { type: 'string' } }, required: ['command'] },
  approvalMode: 'auto',
  sideEffectLevel: 'workspace',
  execute: async (_ctx, args) => runShell(String(args.command ?? '')),
};

// A sub-agent is the same loop one level down, without the spawn tool, so it cannot fork again.
async function subagent(task) {
  if (baseUrl === 'echo') {
    const sleepMatch = String(task).match(/^SLEEP:(\d+):/);
    if (sleepMatch) {
      await sleep(Number(sleepMatch[1]));
      return 'done:' + task;
    }
  }
  const { createDefaultMemoryStore, DEFAULT_EMBED_AGENT, createAssembledLoop, OpenAiChatAdapter } = await loadLoop();
  const { store, surface } = createDefaultMemoryStore({ agent: DEFAULT_EMBED_AGENT });
  const session = surface.createSession({ title: 'sub', mode: 'chat', agentId: DEFAULT_EMBED_AGENT.id });
  surface.appendMessage(session.id, 'user', [{ type: 'text', text: task }]);
  const loop = await createAssembledLoop({
    preset: 'max',
    io: {
      store,
      model: baseUrl === 'echo' ? new EchoModel() : new OpenAiChatAdapter({ apiKey, baseUrl, model, useJsonMode: false }),
      tools: subagentToolList,
    },
  });
  const handle = loop.createHandle(session.id);
  await handle.run();
  const fold = await handle.fold();
  const last = [...fold].reverse().find((m) => m.role === 'assistant');
  return last?.parts?.map((p) => p.text ?? '').join('') ?? '';
}

function taskList(args) {
  if (Array.isArray(args?.tasks)) return args.tasks.map((t) => String(t));
  if (args?.task != null) return [String(args.task)];
  return [];
}

// Sub-agents read and list only. Shell stays on the parent so they cannot run it in parallel.
const subagentToolList = [readTool, listTool];

export function subagentToolNames() {
  return subagentToolList.map((tool) => tool.name);
}

const spawnTool = {
  name: 'spawn_agent',
  description: 'Hand several self-contained subtasks to sub-agents at once. They can read files and return findings in dispatch order. They cannot run a shell.',
  inputSchema: {
    type: 'object',
    properties: {
      tasks: { type: 'array', items: { type: 'string' } },
      task: { type: 'string' },
    },
  },
  approvalMode: 'never',
  sideEffectLevel: 'none',
  execute: async (_ctx, args) => {
    const tasks = taskList(args);
    const bodies = await Promise.all(tasks.map((t) => subagent(t)));
    return text(bodies.map((b, i) => `#${i}\n${b}`).join('\n'));
  },
};

if (isCli) {
  const { createDefaultMemoryStore, DEFAULT_EMBED_AGENT, createAssembledLoop, OpenAiChatAdapter } = await loadLoop();
  const { store, surface } = createDefaultMemoryStore({ agent: DEFAULT_EMBED_AGENT });
  const session = surface.createSession({ title: 'agent', mode: 'chat', agentId: DEFAULT_EMBED_AGENT.id });
  surface.appendMessage(session.id, 'user', [{ type: 'text', text: prompt }]);
  const loop = await createAssembledLoop({
    preset: 'max',
    io: {
      store,
      model: baseUrl === 'echo' ? new EchoModel() : new OpenAiChatAdapter({ apiKey, baseUrl, model, useJsonMode: false }),
      tools: [readTool, listTool, spawnTool],
    },
  });
  process.stderr.write(`preset ${loop.preset} modules ${loop.loadedModules.length}\n`);
  const handle = loop.createHandle(session.id);
  await handle.run();
  const fold = await handle.fold();
  const last = [...fold].reverse().find((m) => m.role === 'assistant');
  const assistantText = last?.parts?.map((p) => p.text ?? '').join('') ?? '';
  process.stdout.write(assistantText + '\n');
}

export { runShell };
