// The page has the conversation, and sends all of it with each question.
const said = [];
const main = document.getElementById("said");
const start = document.getElementById("start");
const form = document.getElementById("ask");
const field = document.getElementById("question");
const button = form.querySelector("button");
const still = matchMedia("(prefers-reduced-motion: reduce)");
let writing = null; // what stops the answer that is being written

// The page goes down with the answer, until its reader goes up.
const page = document.scrollingElement;
let follows = true, last = 0;
addEventListener("scroll", () => {
  if (page.scrollTop < last) follows = false;
  if (page.scrollTop + innerHeight > page.scrollHeight - 40) follows = true;
  last = page.scrollTop;
});
function follow() {
  if (follows) page.scrollTop = page.scrollHeight;
}

function make(name, kind, text) {
  const e = document.createElement(name);
  if (kind) e.className = kind;
  if (text) e.textContent = text;
  return e;
}

function turn(who, text) {
  const box = make("section", "turn");
  const words = make("div", "text");
  box.append(make("h2", "", who), words);
  main.append(box);
  if (text) draw(words, text);
  return { box, words };
}

// ---- the text of an answer -------------------------------------------------

const FADES = 900; // milliseconds

// Models write Markdown: this shows what they use most of it. `marks` says where
// each new piece starts, and when it came.
function draw(to, text, marks = []) {
  const now = performance.now();
  const fresh = still.matches ? [] : marks.filter((m) => now - m.at < FADES);
  const parts = document.createDocumentFragment();
  let block = null, code = false, at = 0;

  const put = (into, from, end) => {
    // A new piece has its own color, by its age.
    while (from < end) {
      const next = fresh.find((m) => m.from >= from && m.from < end) ?? { from: end };
      const own = fresh.findLast((m) => m.from <= from);
      const stop = next.from > from ? next.from : (fresh.find((m) => m.from > from && m.from < end)?.from ?? end);
      if (own) {
        const span = make("span", "new", text.slice(from, stop));
        span.style.setProperty("--left", (1 - (now - own.at) / FADES).toFixed(2));
        into.append(span);
      } else {
        into.append(text.slice(from, stop));
      }
      from = stop;
    }
  };
  const line = (into, from, end) => {
    const signs = /\*\*|`/g;
    let here = into;
    for (;;) {
      signs.lastIndex = from;
      const sign = signs.exec(text);
      const stop = sign && sign.index < end ? sign.index : end;
      put(here, from, stop);
      if (stop === end) return;
      const tag = sign[0] === "`" ? "CODE" : "STRONG";
      if (here.tagName === tag) here = here.parentNode;
      else here.append((here = make(tag)));
      from = stop + sign[0].length;
    }
  };

  for (const raw of text.split("\n")) {
    const end = at + raw.length;
    const item = /^\s*([-*•]|\d+[.)])\s+/.exec(raw), head = /^#+\s+/.exec(raw);
    if (raw.startsWith("```")) {
      code = !code;
      block = null;
      if (code) parts.append(make("pre")), block = parts.lastChild.appendChild(make("code"));
    } else if (code) {
      put(block, at, Math.min(end + 1, text.length));
    } else if (!raw.trim() || /^(---+|\*\*\*+)$/.test(raw)) {
      block = null;
    } else if (item || head) {
      parts.append(make("p", item ? "item" : "head"));
      line(parts.lastChild, head ? at + head[0].length : at, end);
      block = null;
    } else {
      if (block) block.append(document.createElement("br"));
      else parts.append((block = make("p")));
      line(block, at, end);
    }
    at = end + 1;
  }
  to.replaceChildren(parts);
  return fresh.length > 0;
}

// ---- a question ------------------------------------------------------------

// The events of an answer: { kind, data }.
async function* events(answer) {
  const reader = answer.body.pipeThrough(new TextDecoderStream()).getReader();
  let left = "";
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return;
    left += value;
    const whole = left.split("\n\n");
    left = whole.pop();
    for (const event of whole) {
      const kind = /^event: (.*)$/m.exec(event)?.[1] ?? "text";
      yield { kind, data: JSON.parse(/^data: (.*)$/m.exec(event)?.[1] ?? "{}") };
    }
  }
}

async function ask(question) {
  start.hidden = true;
  said.push(question);
  turn("You", question);
  const { box, words } = turn("Qwen");
  const note = make("p", "note", "Reading the question");
  box.append(note);
  main.ariaBusy = "true";
  button.textContent = "Stop";
  follows = true;
  follow();

  let text = "", first = 0, count = 0, ended = "", waits = false;
  const marks = [];
  const paint = () => {
    const more = draw(words, text, marks);
    follow();
    waits = more || writing !== null;
    if (waits) requestAnimationFrame(paint);
  };
  writing = new AbortController();
  try {
    const answer = await fetch("/answers", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ said }),
      signal: writing.signal,
    });
    if (!answer.ok) throw new Error((await answer.json().catch(() => ({}))).error ?? `The server answered ${answer.status}.`);
    for await (const { kind, data } of events(answer)) {
      if (kind === "wait") note.textContent = "The model is answering somebody else. Your question comes next.";
      if (kind === "stop") throw new Error(data.error);
      if (kind === "end") ended = "whole";
      if (kind !== "text") continue;
      first ||= performance.now();
      marks.push({ from: text.length, at: performance.now() });
      text += data.text;
      count++;
      if (count === 1) note.textContent = "", requestAnimationFrame(paint);
    }
    if (!ended) throw new Error("The server stopped before the end of the answer. Ask again.");
  } catch (error) {
    ended = error.name === "AbortError" ? "stopped" : "bad";
    note.classList.toggle("bad", ended === "bad");
    if (ended === "bad") note.textContent = error.message;
  }
  writing = null;
  const speed = count > 1 ? Math.round((count - 1) / (performance.now() - first) * 1000) : 0;
  if (ended !== "bad") note.textContent = `${ended === "stopped" ? "Stopped. " : ""}${speed ? `${speed} pieces of text a second` : ""}`;
  // The model has to find what it said, or the question alone is forgotten.
  if (text) said.push(text);
  else said.pop();
  if (!waits) draw(words, text);
  follow();
  main.ariaBusy = "false";
  button.textContent = "Ask";
  field.focus();
}

form.addEventListener("submit", (event) => {
  event.preventDefault();
  if (writing) return writing.abort();
  const question = field.value.trim();
  if (!question) return;
  field.value = "";
  ask(question);
});
field.addEventListener("keydown", (event) => {
  if (event.key !== "Enter" || event.shiftKey || event.isComposing) return;
  event.preventDefault();
  if (!writing) form.requestSubmit();
});
start.addEventListener("click", (event) => {
  if (event.target.tagName === "BUTTON" && !writing) ask(event.target.textContent);
});
