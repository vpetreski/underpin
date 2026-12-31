// The page: one rulebook on the table, one proof about it, one lever.
import { CUT, RUBY } from "./ruby.js";
import { RubyWorker, TooSlow } from "./ruby-worker.js";
import { Lever } from "./lever.js";
import { STATES, Scene } from "./scene.js";
import { edited, renderRules } from "./rules.js";
import { renderSection } from "./section.js";
import { CARRIERS, FIELDS, OUTCOMES, PRESETS, SUBJECTS, consequence, escape, huge, mark, number, plural, same, seconds, someone, value } from "./words.js";

const $ = (id) => document.getElementById(id);
const all = (selector, inside = document) => [...inside.querySelectorAll(selector)];
const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

const ORIGINAL = CUT.rulebook;
const RULE_STATES = CUT.schema.find((field) => field.name === "state").values;
const LIMIT = 1000; // millionths of requests: 0.1 %
const SAMPLE = 4741; // so many clean requests bring the bound to that limit
const BATCH = 250;

const still = matchMedia("(prefers-reduced-motion: reduce)");
const small = matchMedia("(max-width: 799px)");
const limit = Number(document.documentElement.dataset.limit);

const desk = {
  book: ORIGINAL, // the rulebook on the table
  about: [], // the fields that were changed last
  proof: undefined, // the last proof, if it is about that rulebook
  problem: undefined, // why there is no proof
  state: 0, // where the lever stands
  running: undefined, // the rulebook that the lever has put in use
  evidence: new Map(), // requests and mismatches for each rulebook id
  carrier: "velloway",
};

// ---- the result

function say(state, headline, detail) {
  $("verdict").dataset.state = state;
  $("headline").textContent = headline;
  $("detail").textContent = detail;
}

const ruby = new RubyWorker(limit, (share) => {
  if (desk.proof || desk.loaded) return;
  $("progress").hidden = false;
  $("progress").value = share;
  $("percent") ?? $("detail").append(Object.assign(document.createElement("span"), { id: "percent", ariaHidden: "true" }));
  $("percent").textContent = ` ${Math.round(share * 100)} %`;
  if (share === 1) {
    $("progress").hidden = true;
    say("running", "Proving", "Ruby is here. Every path through both sides is being taken.");
  }
});

let turn = 0;
async function prove() {
  const mine = ++turn;
  const book = desk.book;
  desk.proof = desk.problem = undefined;
  if (desk.loaded) say("running", "Proving", "Every path through the new rules is being taken.");
  else if (mine > 1) say("loading", "Fetching Ruby", "Once more.");
  showProof();
  // Several quick changes need one proof, for the last of them.
  await wait(desk.loaded ? 60 : 0);
  if (mine !== turn) return;
  try {
    await ruby.last;
    if (mine !== turn) return;
    const proof = await ruby.ask("prove", book, desk.about, desk.carrier);
    desk.loaded = true;
    if (mine !== turn) return;
    if (proof.ok) desk.proof = { ...proof, book };
    else desk.problem = { headline: "No proof", detail: `The prover refused: ${proof.message}.` };
  } catch (error) {
    if (mine !== turn) return;
    desk.loaded ||= error instanceof TooSlow;
    desk.problem = error instanceof TooSlow
      ? { headline: "Stopped", detail: `The proof was not done after ${number(limit / 1000)} seconds, so it was stopped. No proof, no move.` }
      : { headline: "Ruby did not start", detail: `${navigator.onLine === false ? "There is no network. " : ""}${error.message} You can read the page, but nothing is proved.` };
  }
  $("progress").hidden = true;
  showProof();
  if (desk.proof && !desk.proof.equal) wouldTrafficTell(desk.proof);
}

function showProof() {
  const { proof, problem } = desk;
  $("again").hidden = !problem;
  $("to-form").hidden = !proof || proof.equal;
  if (problem) say("stopped", problem.headline, problem.detail);
  if (proof?.equal) {
    say("equal", "Nobody's answer changes", `Proved here in ${seconds(proof.ms)}: ${number(proof.paths[0])} paths through the old method, ${number(proof.paths[1])} through the new rules, for all ${huge(proof.applicants)} applicants that the fields allow.`);
  } else if (proof) {
    const { facts, old, new: after } = proof.witness;
    say("apart", "Somebody's answer changes", `The smallest: ${someone(facts.class_code)} in ${facts.state}${facts.revenue ? ` with ${value("revenue", facts.revenue)} of revenue` : ""}. Today ${named(old)}, then ${named(after)}. Found in ${seconds(proof.ms)} on ${number(proof.paths[1])} paths.`);
  }
  showWho(proof);
  showSection(proof);
  showReceipt(proof);
  pointAt(proof?.witness);
  showLever();
}

const named = (answer) => `“${OUTCOMES[answer.outcome].word}${answer.field ? ` for ${SUBJECTS[answer.field]}` : ""}”`;

function showSection(proof) {
  $("section").hidden = !proof;
  if (proof) $("section").innerHTML = renderSection(proof.section);
}

function showReceipt(proof) {
  $("receipt").hidden = !proof;
  if (!proof) return;
  $("receipt").textContent = `The last proof: ${plural(proof.paths[0] + proof.paths[1], "path")}, each run twice, ${number(proof.replays)} replays with plain numbers, diagrams of ${proof.nodes.join(" and ")} nodes, ${seconds(proof.ms)}. The old method was traced once, with the first proof. Rulebook ${proof.rulebook}.`;
}

// Marks the lines that gave the two answers.
function pointAt(witness) {
  for (const line of all(".hit")) line.classList.remove("hit");
  if (!witness) return;
  mine(".before .row", witness.facts.carrier, witness.old).forEach((line) => line.classList.add("hit"));
  mine(".after .rule", witness.facts.carrier, witness.new).forEach((line) => line.classList.add("hit"));
}

function mine(selector, carrier, { reason, field }) {
  return all(selector).filter((line) => line.closest("[data-carrier]")?.dataset.carrier === carrier && line.dataset.reason === reason && (!field || line.dataset.asks === field));
}

// ---- the applicant

const UNREAD = { velloway: ["loss_count_3y", "loss_total_3y"], larkmoor: ["employees"] };

function showWho(proof) {
  const box = $("who");
  box.hidden = !proof || proof.equal;
  if (box.hidden) return;
  const { facts, old, new: after, conditions } = proof.witness;
  const preset = pressed();
  const { left, title, text } = { ...consequence(old.outcome, after.outcome), ...(preset && PRESETS[preset.number]) };
  const fields = Object.keys(facts).filter((name) => !UNREAD[facts.carrier].includes(name));
  const wide = new Set(["class_code"]);
  fields.splice(2, 0, ...fields.splice(fields.indexOf("class_code"), 1));
  const rows = fields.map((name) => `<div class="${wide.has(name) ? "full " : ""}${name in conditions && !["carrier", "line"].includes(name) ? "decides" : ""}"><dt>${FIELDS[name]}</dt><dd>${escape(value(name, facts[name]))}</dd></div>`);
  const stamp = (side, words, answer) => `<div class="stamp ${side} ${OUTCOMES[answer.outcome].mark}"><small>${words}</small>${mark(answer.outcome)}<b>${OUTCOMES[answer.outcome].word}</b>${answer.field ? `<small>${SUBJECTS[answer.field]}</small>` : ""}</div>`;
  box.innerHTML = `<div class="form"><h3>Application</h3><p class="which">The smallest applicant with two answers. Shaded: what decides.</p><dl>${rows.join("")}</dl></div>` +
    `<div class="effect"><div class="answers">${stamp("first", "the old method", old)}${stamp("second", "the new rules", after)}</div>` +
    `<h4>${title}</h4><p>${text}</p>${left ? leaving() : ""}</div><div class="asides">` +
    (preset ? `<p class="aside"><b>Is the new rule wrong?</b> No. ${PRESETS[preset.number].note} The lever locks all the same: the move changes nobody's answer. The repair comes after it, as rulebook version ${preset.version}, with the list of everybody it touches and the name of the person who approved that list.</p>` : "") +
    `<p class="aside" id="traffic-tells">Would traffic have shown it? Sending ${number(SAMPLE)} requests to both sides.</p>${groups(proof.regions)}</div>`;
}

// Somebody who goes out through a door. Nothing else happens, and that is the point.
function leaving() {
  return '<svg class="gone" viewBox="0 0 300 40" aria-hidden="true"><path d="M4 38H296M238 38V6h24v32M262 6l14 5v32l-14 -5"/><path stroke-dasharray="3 6" d="M30 32H214"/><path d="M206 28l8 4l-8 4"/><path fill="#fff" d="M10 20h11v14h-11zM12.500 24h6m-6 3h6"/></svg>';
}

function groups(regions) {
  const words = ({ conditions, old, new: after }) => {
    const who = Object.entries(conditions).filter(([name]) => name !== "carrier").map(([name, text]) => {
      const list = text.split(", ");
      const long = name === "class_code" && list.length > 3 && !text.startsWith("anything");
      return `${SUBJECTS[name]} ${long ? `one of ${list.length}` : text}`;
    });
    return `<li><b>${named(old)} becomes ${named(after)}</b> for ${CARRIERS[conditions.carrier]?.name ?? "both carriers"}: ${escape(who.join("; "))}</li>`;
  };
  const shown = regions.slice(0, 8);
  return `<details class="aside"><summary>Everybody whose answer changes: ${plural(regions.length, "group")}</summary><ul>${shown.map(words).join("")}${regions.length > shown.length ? `<li>and ${plural(regions.length - shown.length, "more group", "more groups")}</li>` : ""}</ul></details>`;
}

async function wouldTrafficTell(proof) {
  const answer = await ruby.ask("traffic", proof.book, SAMPLE, 1930).catch(() => undefined);
  if (desk.proof !== proof || !answer?.ok) return;
  const found = answer.mismatches;
  $("traffic-tells").innerHTML = `<b>Would traffic have shown it?</b> ${number(SAMPLE)} invented requests went to both sides just now. ` +
    (found === 0 ? "Not one got two answers. Shadow traffic alone would have let this through."
      : `${number(found)} got two answers. ${found < 5 ? "Easy to miss, and only because somebody like that happened to ask." : "Shadow traffic would have shown it."}`);
}

// ---- the lever

const evidence = (id) => desk.evidence.get(id) ?? { requests: 0, mismatches: 0, millionths: 1_000_000 };

// The rule of the switch: back always; forward one step, with a proof for exactly this rulebook, and from shadow on
// with a bound that holds for the rulebook that runs.
function forward() {
  const { proof, problem, state, running } = desk;
  const next = STATES[state + 1];
  if (!next) return { free: false, why: "The new rules answer everybody. The old method stands ready." };
  if (problem) return { free: false, why: "Locked. There is no proof." };
  if (!proof) return { free: false, why: "Locked until the proof has run." };
  if (!proof.equal) return { free: false, why: `Locked. ${plural(proof.regions.length, "group")} of applicants would get another answer.${running ? " The requests still go to the rulebook that was proved before." : ""}` };
  if (running && running.rulebook !== proof.rulebook) return { free: false, why: "Locked. This is another rulebook than the one in use. Step back to legacy to start with it." };
  if (state > 0 && evidence(running.rulebook).millionths > LIMIT) return { free: false, why: "Not yet. Too few requests have been compared." };
  const then = ["both sides answer every request, and the old answer counts", "the new rules answer one request in ten; if the sides disagree, the old answer counts", "the new rules answer everybody"];
  return { free: true, why: `Free. After the next step ${then[state]}.` };
}

function showLever() {
  const { free, why } = forward();
  const next = STATES[desk.state + 1];
  lever.show(desk.state, free);
  $("why").textContent = why;
  $("forward").setAttribute("aria-disabled", String(!free));
  $("forward-to").textContent = next ? `To ${next}` : "At the end";
  $("back").setAttribute("aria-disabled", String(desk.state === 0));
  $("back-to").textContent = desk.state ? `Back to ${STATES[desk.state - 1]}` : "Back";
  showTally();
}

function showTally() {
  $("tally").hidden = desk.state === 0;
  if (desk.state === 0) return;
  const { requests, mismatches, millionths } = evidence(desk.running.rulebook);
  $("tally").textContent = `${plural(requests, "request")} compared, ${mismatches === 0 ? "none" : number(mismatches)} with two answers. At most ${(millionths / 10_000).toFixed(millionths < 10_000 ? 2 : 1)} % can still be wrong; the lever needs 0.10 %.`;
}

function pull(direction) {
  if (direction > 0) {
    const { free, why } = forward();
    if (!free) {
      lever.strain();
      $("why").textContent = "";
      requestAnimationFrame(() => ($("why").textContent = why));
      return false;
    }
    if (desk.state === 0) desk.running = desk.proof;
  } else if (desk.state === 0) return false;
  desk.state += direction;
  if (desk.state === 0) desk.running = undefined;
  scenes.forEach((scene) => scene.show(desk.state));
  showLever();
  $("moved").textContent = `The lever is at ${STATES[desk.state]}.`;
  flow();
  return true;
}

// Requests keep arriving. Once a rulebook is in use they are compared, in larger lots until the bound holds.
let stream = 0;
let seed = 0;
async function flow() {
  const mine = ++stream;
  for (let quiet = 0; quiet < 40 && mine === stream; ) {
    await wait(320);
    if (document.hidden) continue;
    const { running, state } = desk;
    const hungry = running && (evidence(running.rulebook).millionths > LIMIT || quiet < 4);
    const count = hungry ? Math.min(BATCH, Math.max(SAMPLE - evidence(running.rulebook).requests, 1) > BATCH ? BATCH : 241) : 12;
    if (!hungry) quiet += 1;
    else if (evidence(running.rulebook).millionths <= LIMIT) quiet += 1;
    if (!hungry && quiet % 3) continue;
    const answer = await ruby.ask("traffic", (running ?? { book: ORIGINAL }).book, count, ++seed).catch(() => undefined);
    if (!answer?.ok || mine !== stream) return;
    if (running) {
      const before = evidence(running.rulebook);
      const requests = before.requests + answer.requests;
      const mismatches = before.mismatches + answer.mismatches;
      const bound = await ruby.ask("bound", mismatches, requests).catch(() => undefined);
      if (!bound?.ok) return;
      desk.evidence.set(running.rulebook, { requests, mismatches, millionths: bound.millionths });
    }
    if (mine !== stream || state !== desk.state) return;
    scenes.forEach((scene) => scene.send(answer.shown));
    if (running) showLever();
  }
}

// ---- changing a rule

let pointerDown = false;
addEventListener("pointerdown", () => (pointerDown = true), true);
for (const end of ["pointerup", "pointercancel"]) addEventListener(end, () => setTimeout(() => (pointerDown = false)), true);

// Drawing the rules again under a finger that is on its way to a button would swallow the click.
async function drawRules() {
  while (pointerDown) await wait(15);
  const focus = document.activeElement?.id;
  for (const box of all(".after [data-carrier]")) box.innerHTML = renderRules(box.dataset.carrier, desk.book, ORIGINAL, RULE_STATES);
  for (const input of all(".after input[inputmode]")) input.style.setProperty("--digits", input.value.length);
  if (focus && document.activeElement?.id !== focus) $(focus)?.focus({ preventScroll: true });
  pointAt(desk.proof?.witness);
}

function put(book, about) {
  $("problem").textContent = "";
  if (same(book, desk.book)) return drawRules();
  Object.assign(desk, { book, about });
  showSlips();
  drawRules();
  prove();
}

function change(target, input) {
  const { at, edit } = target.dataset;
  const result = edited(desk.book, ORIGINAL, at, edit, input);
  if (result.problem) {
    drawRules();
    $("problem").textContent = result.problem;
  } else put(result.book, [result.field]);
}

function withPreset({ carrier, classes, at, remove, insert }) {
  const book = structuredClone(ORIGINAL);
  Object.assign(book.classes, classes);
  if (insert) book.carriers[carrier].splice(at, remove, ...insert);
  return book;
}

const pressed = () => CUT.presets.find((preset) => same(withPreset(preset), desk.book));

function showSlips() {
  const now = pressed()?.number;
  for (const slip of all("[data-preset]")) slip.setAttribute("aria-pressed", String(Number(slip.dataset.preset) === now));
  $("reset").disabled = same(desk.book, ORIGINAL);
}

function showCarrier(carrier) {
  desk.carrier = carrier;
  for (const box of all(".table [data-carrier]")) box.hidden = box.dataset.carrier !== carrier;
  for (const radio of all("[name=carrier]")) radio.checked = radio.value === carrier;
}

// ---- start

const lever = new Lever(document.querySelector(".lever"), still, pull);
const scenes = ["wide", "narrow"].map((name) => new Scene(document.querySelector(`.scene.${name}`), name, still));
for (const scene of scenes) {
  const send = scene.send.bind(scene);
  scene.send = (shown) => (scene.at.small === small.matches ? send(shown) : undefined);
}
document.querySelector(".middle").insertAdjacentHTML("beforeend", '<p id="moved" class="hidden" role="status"></p>');

const rules = $("rules");
rules.addEventListener("click", ({ target }) => {
  const button = target.closest("button[data-edit]");
  if (button) change(button, button.dataset.by ?? button.dataset.item);
});
rules.addEventListener("change", ({ target }) => target.dataset.edit && change(target, target.value));
rules.addEventListener("keydown", (event) => {
  if (event.target.dataset.edit !== "number") return;
  const by = { ArrowUp: 1, ArrowDown: -1 }[event.key];
  if (by) {
    event.preventDefault();
    change({ dataset: { at: event.target.dataset.at, edit: "step" } }, by);
  }
});
// A rule and the line of the old method that gives the same answer belong together.
for (const type of ["pointerover", "focusin"]) {
  rules.addEventListener(type, ({ target }) => {
    const rule = target.closest(".rule");
    for (const line of all(".row.link")) line.classList.remove("link");
    if (rule) mine(".before .row", desk.carrier, { reason: rule.dataset.reason, field: rule.dataset.asks }).forEach((line) => line.classList.add("link"));
  });
}
for (const slip of all("[data-preset]")) {
  slip.addEventListener("click", () => {
    const preset = CUT.presets.find(({ number: which }) => which === Number(slip.dataset.preset));
    if (pressed() === preset) return put(ORIGINAL, []);
    showCarrier(preset.carrier);
    put(withPreset(preset), PRESETS[preset.number].fields);
  });
}
$("reset").addEventListener("click", () => {
  put(ORIGINAL, []);
  document.querySelector("[data-preset]").focus({ preventScroll: true });
});
for (const radio of all("[name=carrier]")) {
  radio.addEventListener("change", async () => {
    showCarrier(radio.value);
    const proof = desk.proof;
    if (!proof?.equal) return;
    const answer = await ruby.ask("section", radio.value).catch(() => undefined);
    if (answer?.ok && desk.proof === proof && desk.carrier === radio.value) showSection(Object.assign(proof, { section: answer.section }));
  });
}
$("back").addEventListener("click", () => pull(-1));
$("forward").addEventListener("click", () => pull(1));
$("again").addEventListener("click", () => prove());
$("to-form").addEventListener("click", () => $("who").focus({ preventScroll: true }));

function begin() {
  if (typeof WebAssembly !== "object" || typeof WebAssembly.compileStreaming !== "function") {
    say("stopped", "This browser cannot run the proof", "WebAssembly is missing or switched off, for example by a lockdown mode or a company rule. Open the page in another browser, or clone the repository and run: ruby site/test/ruby_test.rb");
    $("why").textContent = "Locked. There is no proof.";
    for (const radio of all("[name=carrier]")) radio.disabled = false; // both can still be read
    return;
  }
  for (const control of all("button, input, select")) control.disabled = control.id === "reset";
  drawRules();
  say("loading", "Fetching Ruby", `The proof runs on your machine, so Ruby comes first: ${(RUBY.packedSize / 1e6).toFixed(1)} MB. Everything can be read meanwhile.`);
  showCarrier("velloway");
  prove().then(flow);
}
begin();
