#!/usr/bin/env node
// Node 20+. No packages or shell commands needed; Ollama owns the model cache.
import { parseArgs } from 'node:util';
import { pathToFileURL } from 'node:url';

// Operator planning estimates, not measured hardware requirements. Named tags can
// change upstream; revisit these budgets when updating the catalogue.
export const MODELS = Object.freeze([
  { name: 'llama3.2:1b', memoryGiB: 3, diskGiB: 3, purpose: 'Small fallback; validate analysis quality', source: 'https://ollama.com/library/llama3.2:1b' },
  { name: 'gemma4:e2b', memoryGiB: 8, diskGiB: 10, purpose: 'Entry Gemma 4 edge model', source: 'https://ollama.com/library/gemma4' },
  { name: 'gemma4:e4b', memoryGiB: 12, diskGiB: 12, purpose: 'Larger Gemma 4 edge model', source: 'https://ollama.com/library/gemma4' },
  { name: 'gemma4:12b', memoryGiB: 16, diskGiB: 16, purpose: 'Higher capacity workstation option', source: 'https://ollama.com/library/gemma4' },
]);

function positiveBudget(value, option) {
  const number = Number(value);
  if (!Number.isFinite(number) || number <= 0) {
    throw new Error(`${option} must be a positive number.`);
  }
  return number;
}

export function selectModel(name, memoryGiB, diskGiB) {
  positiveBudget(memoryGiB, '--memory-gib');
  positiveBudget(diskGiB, '--disk-gib');
  const fits = model => model.memoryGiB <= memoryGiB && model.diskGiB <= diskGiB;
  if (name === 'auto') {
    const model = MODELS.filter(fits).at(-1);
    if (!model) throw new Error('No catalogue model fits these budgets. Nothing downloaded.');
    return model;
  }
  const model = MODELS.find(model => model.name === name);
  if (!model) throw new Error('Unknown model. Use list for supported local model tags.');
  if (!fits(model)) throw new Error(`${name} exceeds the supplied memory or disk budget. Nothing downloaded.`);
  return model;
}

export function endpoint(value) {
  const url = new URL(value);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password ||
      url.search || url.hash || url.pathname !== '/') {
    throw new Error('--url must be an HTTP(S) origin without credentials, path, query, or fragment.');
  }
  return url.origin;
}

// JSON records may span network chunks. An HTTP 200 can still contain an error,
// and a dropped connection must never be reported as a successful installation.
export async function readProgress(body, onProgress) {
  const decoder = new TextDecoder();
  let pending = '';
  let success = false;
  const accept = line => {
    if (!line.trim()) return;
    const event = JSON.parse(line);
    if (event.error) throw new Error(`Ollama: ${event.error}`);
    if (typeof event.status !== 'string') throw new Error('Invalid Ollama progress record.');
    if (event.status === 'success') success = true;
    onProgress(event);
  };
  for await (const chunk of body) {
    pending += decoder.decode(chunk, { stream: true });
    let newline;
    while ((newline = pending.indexOf('\n')) !== -1) {
      if (newline > 1024 * 1024) throw new Error('Oversized Ollama progress record.');
      accept(pending.slice(0, newline));
      pending = pending.slice(newline + 1);
    }
    if (pending.length > 1024 * 1024) throw new Error('Oversized Ollama progress record.');
  }
  pending += decoder.decode();
  accept(pending);
  if (!success) throw new Error('Download ended without confirmation of success; rerun to retry.');
}

export async function pullModel(url, name, { signal, onProgress = () => {} } = {}) {
  // Restrict downloads to reviewed local tags, including when used as a module.
  if (!MODELS.some(model => model.name === name)) throw new Error('Unknown local model.');
  const response = await fetch(`${endpoint(url)}/api/pull`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ model: name, stream: true }),
    signal,
    redirect: 'error',
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error(`Ollama returned HTTP ${response.status}. Check its version, logs, and model availability.`);
  }
  if (!response.body) throw new Error('Ollama returned no download progress.');
  await readProgress(response.body, onProgress);
}

const HELP = `Robolog local model manager (Node 20+; running Ollama required for pull)

  node scripts/model-manager.mjs list
  node scripts/model-manager.mjs recommend --memory-gib 8 --disk-gib 10
  node scripts/model-manager.mjs pull auto --memory-gib 8 --disk-gib 10
  node scripts/model-manager.mjs pull gemma4:e2b --memory-gib 8 --disk-gib 10

  --url http://127.0.0.1:11434   Target Ollama server (or OLLAMA_URL)

Budgets are GiB available FOR THE MODEL on the Ollama machine, after reserving
resources for Robolog and the OS. Use the Ollama container's memory limit when
containerized. Estimates assume short text prompts; they do not guarantee fit or
speed. Downloads go to that server's Ollama cache, not to the browser. No model
is activated automatically. Ctrl+C cancels this request; rerun to retry.
`;

export async function main(args = process.argv.slice(2)) {
  const { values, positionals } = parseArgs({ args, allowPositionals: true, options: {
    'memory-gib': { type: 'string' },
    'disk-gib': { type: 'string' },
    url: { type: 'string' },
    help: { type: 'boolean', short: 'h' },
  } });
  if (values.help || !positionals.length) return console.log(HELP);
  const [command, name = 'auto'] = positionals;
  if (!['list', 'recommend', 'pull'].includes(command) ||
      positionals.length > (command === 'pull' ? 2 : 1)) throw new Error(HELP);
  if (command === 'list') {
    console.table(MODELS.map(({ source, ...model }) => model));
    return;
  }
  const memory = positiveBudget(values['memory-gib'], '--memory-gib');
  const disk = positiveBudget(values['disk-gib'], '--disk-gib');
  const model = selectModel(name, memory, disk);
  console.log(`Candidate: ${model.name} (planning budgets: ${model.memoryGiB} GiB memory, ${model.diskGiB} GiB disk).`);
  console.log('Estimate only: validate latency and log-analysis quality on your hardware.');
  console.log(`Model information and license: ${model.source}`);
  if (command === 'recommend') return;

  const url = endpoint(values.url || process.env.OLLAMA_URL || 'http://127.0.0.1:11434');
  console.log(`Downloading to the Ollama cache at ${url}`);
  const controller = new AbortController();
  const cancel = () => controller.abort(new Error('Download request cancelled.'));
  process.once('SIGINT', cancel);
  // Bound the entire request, including reading the streamed response body.
  const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(60 * 60 * 1000)]);
  let previous = '';
  try {
    await pullModel(url, model.name, { signal, onProgress(event) {
      const percent = event.total > 0 && Number.isFinite(event.completed)
        ? ` ${Math.min(100, Math.floor(event.completed / event.total * 100))}%` : '';
      const message = `${event.status}${event.digest ? ` ${event.digest.slice(0, 19)}` : ''}${percent}`;
      if (message !== previous) console.log(message);
      previous = message;
    } });
    console.log(`Downloaded. To use after restart, set MODEL_NAME=${model.name} in the analyzer deployment configuration.`);
    console.log('Or select the installed model on the dashboard Configuration page (selection lasts until analyzer restart).');
  } finally {
    process.removeListener('SIGINT', cancel);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch(error => {
    console.error(`Model manager: ${error.message}`);
    process.exitCode = 1;
  });
}
