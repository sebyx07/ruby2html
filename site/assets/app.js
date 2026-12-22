// The page. Everything that comes from Ruby is shown with textContent, or in
// the preview's sandboxed frame; nothing here writes HTML.
import { CrashError, DownloadError, Engine, TimeoutError } from './engine.js';

const RENDER_LIMIT = 5_000; // somebody's endless loop
const READ_LIMIT = 60_000; // lint and convert run our code, which first loads a parser
const TYPING_PAUSE = 300;
const SLOW = 500;
const WAITING = 'Waiting for Ruby…';
const SHARED_LIMIT = 100_000; // characters of code in a link
const HOST = 'cdn.jsdelivr.net';

const $ = (id) => document.getElementById(id);
const config = JSON.parse($('app').dataset.config);

// The policy (trusted-types playground) lets only these two uses through.
const unchecked = { createHTML: (html) => html, createScriptURL: (url) => url };
const trusted = window.trustedTypes?.createPolicy('playground', unchecked) ?? unchecked;

const engine = new Engine(config, {
  createWorker: (sources) => {
    const url = URL.createObjectURL(new Blob(sources, { type: 'text/javascript' }));
    try {
      return new Worker(trusted.createScriptURL(url), { name: 'ruby' });
    } finally {
      setTimeout(() => URL.revokeObjectURL(url), 10_000);
    }
  },
  onProgress: (part) => { $('progress').value = part; },
});

function element(name, text, attributes = {}) {
  const node = document.createElement(name);
  node.textContent = text;
  for (const [key, value] of Object.entries(attributes)) node.setAttribute(key, value);
  return node;
}

// Text with `code` in it, as the linter writes it.
function prose(name, text) {
  const node = element(name, '');
  node.append(...text.split('`').map((part, index) => (index % 2 ? element('code', part) : part)));
  return node;
}

// For screen readers. The same words twice are not news.
function announce(text) {
  if ($('announcer').textContent !== text) $('announcer').textContent = text;
}

function count(number, noun) {
  return `${number} ${noun}${number === 1 ? '' : 's'}`;
}

// An editor with its button, line numbers, notice and messages (site/editor.rb).
class Pane {
  #timer;
  #turn = 0;
  #notice = '';
  #own = false; // the visitor has typed in it
  #drafts = []; // what the visitor had typed, when something else took its place

  // show(source, wanted) asks Ruby (see ask) and displays the answer; wanted()
  // turns false once a newer request has replaced this one.
  constructor(name, show) {
    this.name = name;
    this.show = show;
    this.held = false; // the code came from elsewhere: only the button runs it
    for (const part of ['source', 'lines', 'example', 'run', 'share', 'bar', 'notice', 'restore', 'messages', 'output', 'facts', 'open']) {
      this[part] = $(`${name}-${part}`);
    }

    this.source.addEventListener('input', () => this.#edited());
    this.source.addEventListener('scroll', () => { this.lines.scrollTop = this.source.scrollTop; });
    this.source.addEventListener('keydown', (event) => this.#key(event));
    this.run.addEventListener('click', () => this.go());
    this.share.addEventListener('click', () => share(this));
    this.restore.addEventListener('click', () => this.#restoreDraft());
    this.example.addEventListener('change', () => {
      this.loadExample(this.example.value);
      this.go();
    });
  }

  loadExample(key) {
    this.load(config.examples[this.name][key], { example: key });
  }

  load(source, { example = '', notice = '', own = false }) {
    clearTimeout(this.#timer); // or an edit just before would run what comes now
    this.#keepDraft('push');
    this.#own = own;
    this.source.value = source;
    this.source.scrollTop = 0;
    this.example.value = example;
    this.held = notice !== '';
    this.#notify(notice);
    this.#turn += 1; // an answer about the code that was here is no longer wanted
    this.#number();
    this.say();
  }

  go() {
    this.held = false;
    this.#notify('');
    if ($('engine').dataset.phase === 'failed') return start();
    this.#refresh();
  }

  // The answer, or null when it is no longer wanted. A failure of Ruby itself
  // is an answer with an error, like one in the code.
  async ask(op, source, { limit, wanted }) {
    // Ruby may still be loading, or starting again: say what the wait is for.
    const facts = this.facts.textContent;
    const waiting = setTimeout(() => { if (wanted()) this.facts.textContent = WAITING; }, SLOW);
    try {
      const answer = await engine.call(op, source, { limit, wanted });
      return wanted() ? answer : null;
    } catch (error) {
      return wanted() ? { error: this.#failure(error, limit) } : null;
    } finally {
      clearTimeout(waiting);
      if (this.facts.textContent === WAITING) this.facts.textContent = facts;
    }
  }

  // The output is older than the code.
  outdated() {
    this.#offer(false);
    this.output.classList.add('stale');
    this.facts.textContent = this.output.textContent ? 'From before the error' : '';
  }

  current(facts = '') {
    this.#offer(this.output.textContent !== '');
    this.output.classList.remove('stale');
    this.facts.textContent = facts;
  }

  // Replaces the messages under the editor.
  say(...nodes) {
    this.messages.replaceChildren(...nodes);
  }

  problem({ type, message, line, hint }) {
    const box = element('div', '', { class: 'problem' });
    box.append(element('strong', type));
    if (line) box.append(' ', this.#lineButton(line));
    box.append(element('pre', message));
    if (hint) box.append(prose('p', hint));
    announce(`${type}${line ? ` in line ${line}` : ''}.`);
    return box;
  }

  findings(list) {
    const items = list.map(({ line, rule, severity, message, hint }) => {
      const item = element('li', '', { class: severity });
      item.append(this.#lineButton(line), ' ', element('strong', severity), ' ', prose('span', message));
      if (hint) item.append(prose('p', hint));
      item.append(element('p', `Rule: ${rule}`));
      return item;
    });
    const box = element('ul', '', { class: 'findings', 'aria-label': 'Findings' });
    box.append(...items);
    return box;
  }

  // A loop isn't run again until the button is pressed.
  #failure(error, limit) {
    if (error instanceof TimeoutError) {
      this.held = true;
      return {
        type: 'Stopped', message: `No result after ${limit / 1000} seconds: is there an endless loop?`,
        hint: `Ruby was restarted. Press ${this.run.textContent} to try again.`,
      };
    }
    if (error instanceof CrashError) return { type: 'Ruby stopped', message: error.message, hint: 'It was restarted.' };
    return { type: 'Ruby is not running', message: error.message };
  }

  // "Open in Write" is for the output of the code in the editor, not of older code.
  #offer(available) {
    if (this.open) this.open.disabled = !available;
  }

  // Nothing typed is lost to an example, a link or a conversion.
  #keepDraft(where) {
    if (!this.#own || !this.source.value.trim()) return;
    const notice = this.held ? this.#notice || `Press ${this.run.textContent} to try this again.` : '';
    this.#drafts[where]({ source: this.source.value, notice });
    this.#own = false;
  }

  // The latest one; the draft it replaces goes to the end of the line, so that
  // pressing the button again reaches all of them.
  #restoreDraft() {
    const { source, notice } = this.#drafts.pop();
    this.#keepDraft('unshift');
    if (notice) {
      hold(this, source, notice, { own: true });
    } else {
      this.load(source, { own: true });
      this.go();
    }
    this.source.focus();
  }

  #notify(notice) {
    this.#notice = notice;
    this.notice.textContent = notice || 'Your draft is kept.';
    this.restore.hidden = !this.#drafts.length;
    this.bar.hidden = !notice && !this.#drafts.length;
  }

  #edited() {
    this.#own = true;
    this.#offer(false);
    this.#number();
    this.example.value = '';
    clearTimeout(this.#timer);
    if (!this.held && $('engine').dataset.phase === 'ready') this.#timer = setTimeout(() => this.#refresh(), TYPING_PAUSE);
  }

  #refresh() {
    clearTimeout(this.#timer);
    this.#offer(false);
    this.#turn += 1;
    const turn = this.#turn;
    return this.show(this.source.value, () => turn === this.#turn);
  }

  #number() {
    const last = this.source.value.split('\n').length;
    this.lines.textContent = Array.from({ length: last }, (_, index) => index + 1).join('\n');
    this.lines.scrollTop = this.source.scrollTop;
  }

  // Ctrl+Enter runs. Enter keeps the indentation, one step deeper after a line
  // that opens a block. Tab is left alone: it moves on to the next control.
  #key(event) {
    if (event.key !== 'Enter' || event.isComposing) return;
    if (event.ctrlKey || event.metaKey) {
      event.preventDefault();
      this.go();
    } else if (!event.shiftKey && !event.altKey) {
      const before = this.source.value.slice(0, this.source.selectionStart).split('\n').at(-1);
      const indent = before.match(/^[ \t]*/)[0] + (/(?:\bdo|\{)(?:\s*\|[^|]*\|)?\s*$/.test(before) ? '  ' : '');
      // execCommand is the one way that keeps undo working.
      if (indent && document.execCommand('insertText', false, `\n${indent}`)) event.preventDefault();
    }
  }

  #lineButton(line) {
    const button = element('button', `Line ${line}`, { type: 'button', class: 'line' });
    button.addEventListener('click', () => {
      const lines = this.source.value.split('\n');
      const start = lines.slice(0, line - 1).reduce((sum, text) => sum + text.length + 1, 0);
      this.source.focus();
      this.source.setSelectionRange(start, start + (lines[line - 1] ?? '').length);
      this.source.scrollTop = (line - 3) * parseFloat(getComputedStyle(this.source).lineHeight);
    });
    return button;
  }
}

// --- Write -------------------------------------------------------------------

let page = config.first; // { html, pretty } of the output on show

const write = new Pane('write', async (source, wanted) => {
  const answer = await write.ask('render', source, { limit: RENDER_LIMIT, wanted });
  if (!answer) return;

  const messages = [];
  if (answer.error) {
    write.outdated();
    messages.push(write.problem(answer.error));
  } else {
    showPage(answer);
  }
  if (answer.printed) {
    messages.push(element('h3', 'Printed'), element('pre', answer.printed, { class: 'printed' }));
  }
  write.say(...messages);
  if (answer.error?.type === 'SyntaxError') return; // the linter has nothing to add

  const { findings, error } = await write.ask('lint', source, { limit: READ_LIMIT, wanted }) ?? {};
  if (error) write.say(...messages, write.problem(error));
  if (!findings) return;
  if (findings.length) write.say(...messages, write.findings(findings));
  if (!answer.error) announce(findings.length ? `Rendered. ${count(findings.length, 'finding')}.` : 'Rendered.');
});

function showPage(answer) {
  page = answer;
  const size = `${answer.bytes.toLocaleString('en')} bytes`;
  write.current(answer.truncated ? `The first ${size}` : size);
  showPreview(answer.preview);
  showMarkup();
}

// A link may still name its own frame as its target. The policy blocks where it
// leads, which leaves an empty frame, so the preview is put back.
let previewLoading = true;

function showPreview(html) {
  previewLoading = true;
  $('preview').srcdoc = trusted.createHTML(html);
}

$('preview').addEventListener('load', () => {
  if (previewLoading) previewLoading = false;
  else showPreview($('preview').srcdoc);
});

function showMarkup() {
  const view = document.querySelector('input[name=view]:checked').value;
  write.output.textContent = view === 'raw' ? page.html : page.pretty;
  write.output.classList.toggle('wrapped', view === 'raw');
}

for (const input of document.querySelectorAll('input[name=view]')) input.addEventListener('change', showMarkup);
$('write-copy').addEventListener('click', (event) => copy(event.currentTarget, page.html));

// --- Convert -----------------------------------------------------------------

const convert = new Pane('convert', async (source, wanted) => {
  const answer = await convert.ask('convert', source, { limit: READ_LIMIT, wanted });
  if (!answer) return;
  if (answer.error) {
    convert.outdated();
    convert.say(convert.problem(answer.error));
    return;
  }

  convert.output.textContent = answer.code;
  convert.current();
  const notes = element('ul', '', { class: 'findings', 'aria-label': 'Check these' });
  for (const warning of answer.warnings) {
    const note = element('li', '', { class: 'warning' });
    note.append(prose('span', warning));
    notes.append(note);
  }
  convert.say(...(answer.warnings.length ? [notes] : []));
  announce(answer.warnings.length ? `Converted. ${count(answer.warnings.length, 'note')}.` : 'Converted.');
});

$('convert-copy').addEventListener('click', (event) => copy(event.currentTarget, convert.output.textContent));
$('convert-open').addEventListener('click', () => {
  hold(write, convert.output.textContent, 'This is the converted code. Press Run to render it.');
  select('write');
  write.run.focus();
});

// Code to look at first: nothing runs, and no older output stands next to it.
function hold(pane, source, notice, { own = false } = {}) {
  pane.load(source, { notice, own });
  announce(notice);
  if (pane === write) {
    page = { html: '', pretty: '' };
    showPreview('');
  }
  pane.output.textContent = '';
  pane.current('Not run yet');
}

// --- Tabs --------------------------------------------------------------------

const tabs = [...document.querySelectorAll('[role=tab]')];

function select(name) {
  for (const tab of tabs) {
    const current = tab.id === `${name}-tab`;
    tab.setAttribute('aria-selected', current);
    tab.tabIndex = current ? 0 : -1;
    $(tab.getAttribute('aria-controls')).hidden = !current;
  }
}

function open(name) {
  select(name);
  if (name === 'convert' && !convert.held && !convert.output.textContent) convert.go();
}

for (const [index, tab] of tabs.entries()) {
  tab.addEventListener('click', () => open(tab.getAttribute('aria-controls')));
  tab.addEventListener('keydown', ({ key }) => {
    const target = { ArrowRight: index + 1, ArrowLeft: index - 1, Home: 0, End: tabs.length - 1 }[key];
    if (target === undefined) return;
    const next = tabs[(target + tabs.length) % tabs.length];
    next.focus();
    next.click();
  });
}

// --- Links -------------------------------------------------------------------

// #write=<code> or #convert=<code>, deflated and in URL-safe base64. A browser
// never sends the fragment of a URL to a server.
async function pack(source) {
  const stream = new Blob([source]).stream().pipeThrough(new CompressionStream('deflate-raw'));
  const bytes = new Uint8Array(await new Response(stream).arrayBuffer());
  const binary = Array.from(bytes, (byte) => String.fromCharCode(byte)).join('');
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
}

// Stops at SHARED_LIMIT: a short link can unpack to gigabytes.
async function unpack(packed) {
  const binary = atob(packed.replaceAll('-', '+').replaceAll('_', '/'));
  const bytes = Uint8Array.from(binary, (char) => char.charCodeAt(0));
  const reader = new Blob([bytes]).stream()
    .pipeThrough(new DecompressionStream('deflate-raw')).pipeThrough(new TextDecoderStream()).getReader();
  let source = '';
  for (let part = await reader.read(); !part.done; part = await reader.read()) {
    source += part.value;
    if (source.length > SHARED_LIMIT) {
      reader.cancel();
      throw new Error('too long');
    }
  }
  return source;
}

async function share(pane) {
  if (pane.source.value.length > SHARED_LIMIT) return confirmOn(pane.share, 'Too long for a link');
  const url = new URL(window.location.href);
  url.hash = `${pane.name}=${await pack(pane.source.value)}`;
  history.replaceState(null, '', url);
  await copy(pane.share, url.href, 'It is in the address bar');
}

// Fills the editor from the address. Whoever made the link wrote the code, so
// it waits for the visitor. Chat programs cut links and add punctuation: a link
// that can't be read says so, instead of opening the first example.
async function openLink() {
  const [, name, packed] = window.location.hash.match(/^#(write|convert)=(.*)$/) ?? [];
  if (!name) return;

  const pane = name === 'write' ? write : convert;
  select(name);
  try {
    hold(pane, await unpack(packed), `This code came with the link. Read it, then press ${pane.run.textContent}.`);
  } catch {
    hold(pane, '', 'This link is damaged or cut off, so there is no code to show.');
  }
}

async function copy(button, text, otherwise = 'Not copied') {
  try {
    await navigator.clipboard.writeText(text);
    confirmOn(button, 'Copied');
  } catch {
    confirmOn(button, otherwise);
  }
}

function confirmOn(button, text) {
  button.dataset.label ??= button.textContent;
  button.textContent = text;
  announce(text);
  clearTimeout(button.timer);
  button.timer = setTimeout(() => { button.textContent = button.dataset.label; }, 2_000);
}

// --- Start -------------------------------------------------------------------

function status(phase, text) {
  $('engine').dataset.phase = phase;
  $('status').textContent = text;
  $('progress').hidden = phase !== 'loading';
  $('retry').hidden = phase !== 'failed';
}

async function startEngine() {
  if (!Engine.supported) {
    status('unsupported', 'This browser has WebAssembly switched off or is too old for it, so Ruby can’t run here. '
      + 'The HTML shown is the output of the first example.');
    return false;
  }
  status('loading', 'Downloading Ruby, about 8 MB. The next visit takes it from the browser’s cache.');
  try {
    const { version } = await engine.start();
    status('ready', `Running ${version}, in your browser. Your code isn’t sent anywhere.`);
    return true;
  } catch (error) {
    status('failed', error instanceof DownloadError
      ? `Ruby could not be downloaded from ${HOST}. Check your connection, and whether something blocks that site. (${error.message})`
      : `Ruby could not be started. (${error.message})`);
    return false;
  }
}

async function start() {
  if (!await startEngine()) return;
  const pane = $('convert').hidden ? write : convert;
  if (!pane.held) pane.go();
}

$('retry').addEventListener('click', start);
window.addEventListener('hashchange', openLink);

// On the way back from another page, and in some after a reload, a browser puts
// the visitor's code back into the form, at the latest before pageshow. It waits
// for the button: it may once have come with a link.
await new Promise((shown) => { window.addEventListener('pageshow', shown, { once: true }); });
for (const pane of [write, convert]) {
  const found = pane.source.value;
  if (found === pane.source.defaultValue) pane.loadExample(Object.keys(config.examples[pane.name])[0]);
  else hold(pane, found, `This is what you had here. Press ${pane.run.textContent} to go on.`, { own: true });
}
await openLink();
await start();
