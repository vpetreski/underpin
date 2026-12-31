// The rules of one carrier as sentences whose values can be edited. The build renders them once, so that they can be
// read before anything else has loaded; the page renders them again after every change.
import { CARRIERS, COMPARISONS, LINES, OUTCOMES, SIGNS, SUBJECTS, className, escape, mark, number, same } from "./words.js";

const STATIC = { missing: (name) => `${name} is missing` };
const subject = (field) => SUBJECTS[field];
const id = (...parts) => `r-${parts.join("-")}`;

function comparison(place, given, before) {
  const operator = Object.keys(given).find((key) => key in COMPARISONS);
  const name = subject(given.field);
  const options = Object.entries(COMPARISONS).map(
    ([key, words]) => `<option value="${key}"${key === operator ? " selected" : ""}>${SIGNS[key]} ${words}</option>`,
  );
  const was = before && !same(before, given)
    ? `<span class="was">before: ${COMPARISONS[Object.keys(before).find((key) => key in COMPARISONS)]} ${number(Object.values(before).find(Number.isInteger))}</span>` : "";
  return `${name} is <span class="edit"><select id="${id(place, "op")}" data-at="${place}" data-edit="operator" aria-label="Comparison for ${name}">${options.join("")}</select>` +
    `<button type="button" class="step" id="${id(place, "less")}" data-at="${place}" data-edit="step" data-by="-1" aria-label="${name}: one less">−</button>` +
    `<input id="${id(place, "n")}" data-at="${place}" data-edit="number" inputmode="numeric" autocomplete="off" spellcheck="false" size="${Math.max(number(given[operator]).length, 3)}" value="${number(given[operator])}" aria-label="Limit for ${name}">` +
    `<button type="button" class="step" id="${id(place, "more")}" data-at="${place}" data-edit="step" data-by="1" aria-label="${name}: one more">+</button></span>${was}`;
}

function list(place, given, before, known) {
  const operator = "in" in given ? "in" : "not_in";
  const chosen = given[operator];
  const original = before?.[operator] ?? chosen;
  const text = given.field === "class";
  const shown = [...original, ...chosen.filter((item) => !original.includes(item))];
  const chips = shown.map((item) => {
    const on = chosen.includes(item);
    const label = text && item !== "unknown" ? `${escape(className(item))} <small>${item}</small>` : escape(LINES[item] ?? item.replace("_", " "));
    return `<button type="button" class="chip${on ? "" : " off"}${text ? " code" : ""}" id="${id(place, item)}" data-at="${place}" data-edit="item" data-item="${item}" aria-pressed="${on}">${label}</button>`;
  });
  const rest = (known[given.field] ?? []).filter((item) => !shown.includes(item));
  const what = { class: "a class", state: "a state" }[given.field];
  const add = what && rest.length
    ? `<select class="add" id="${id(place, "add")}" data-at="${place}" data-edit="add" aria-label="Add ${what}"><option value="">add ${what}</option>${rest.map((item) => `<option value="${item}">${item} ${text ? escape(className(item)) : ""}</option>`).join("")}</select>` : "";
  return `${subject(given.field)} is ${operator === "in" ? (shown.length > 1 ? "one of" : "") : shown.length > 1 ? "none of" : "not"} <span class="chips">${chips.join("")}${add}</span>`;
}

function condition(place, given, before, known) {
  if ("missing" in given) return STATIC.missing(subject(given.field));
  if ("before" in given) {
    return `${subject(given.field)} is before <input type="date" id="${id(place, "day")}" data-at="${place}" data-edit="day" min="2000-01-01" max="2099-12-31" value="${given.before}" aria-label="Limit for ${subject(given.field)}">`;
  }
  if ("in" in given || "not_in" in given) return list(place, given, before, known);
  return comparison(place, given, before);
}

// Not a rule of one carrier: what an old class code stands for. It is shown once it has more than one meaning.
function split(book, original) {
  return Object.entries(book.classes).filter(([code, parts]) => !same(parts, original.classes[code])).map(([code, parts]) =>
    `<li class="rule changed" data-reason="class_split" data-asks="class_code">${mark("needs_answer")} <b>${OUTCOMES.needs_answer.word}</b> which business it is, if a rule treats these differently. The code ${escape(code)} stands for ${parts.map((part) => `<b>${escape(className(part))}</b>`).join(", ").replace(/, (?!.*, )/, " or ")}.` +
    `<span class="was">before: only ${original.classes[code].map(className).join(", ")}</span></li>`).join("");
}

// `original` is rulebook 1. A rule that is not in it is marked as changed.
export function renderRules(carrier, book, original, states) {
  const known = { class: [...new Set(Object.values(original.classes).flat())], state: states };
  const before = original.carriers[carrier];
  const rules = book.carriers[carrier];
  const moved = rules.length !== before.length;
  const items = rules.map((rule, at) => {
    const old = moved ? before.find((item) => same(item, rule)) : before[at];
    const changed = !same(old, rule);
    const place = (index) => `${carrier}-${at}-${index}`;
    const conditions = rule.when.map((given, index) => condition(place(index), given, old?.when[index], known));
    const { outcome, field, reason } = rule.then;
    const answer = `${mark(outcome)}<b>${OUTCOMES[outcome].word}</b>${field && !rule.when.some((given) => subject(given.field) === subject(field)) ? ` for ${subject(field)}` : ""}`;
    return `<li class="rule${changed ? " changed" : ""}" data-reason="${reason}"${field ? ` data-asks="${field}"` : ""}><span class="answer">${answer}</span> <span class="when">${conditions.length ? `if ${conditions.join(" and ")}` : "otherwise"}</span></li>`;
  });
  return `<ol class="rules" aria-label="Rules of ${escape(CARRIERS[carrier].name)}, read from top to bottom">${split(book, original)}${items.join("")}</ol>`;
}

// Changes one value and returns a new rulebook, or a sentence that says why not.
export function edited(book, original, place, kind, input) {
  const [carrier, at, index] = place.split("-");
  const next = structuredClone(book);
  const given = next.carriers[carrier][at].when[index];
  const operator = Object.keys(given).find((key) => key !== "field");
  if (kind === "operator") {
    const limit = given[operator];
    delete given[operator];
    given[input] = limit;
  } else if (kind === "number" || kind === "step") {
    const typed = kind === "step" ? given[operator] + Number(input) : Number(input.replace(/[\s,$_]/g, "") || NaN);
    if (!Number.isInteger(typed) || typed < 0 || typed > 1_000_000_000) return { problem: "A limit is a whole number from 0 to 1,000,000,000." };
    given[operator] = typed;
  } else if (kind === "day") {
    if (!/^20\d\d-\d\d-\d\d$/.test(input)) return { problem: "That is not a day between 2000 and 2099." };
    given[operator] = input;
  } else {
    const list = given[operator];
    given[operator] = list.includes(input) ? list.filter((item) => item !== input) : [...list, input];
    if (!given[operator].length) return { problem: "A list cannot be empty. Put another one in first." };
    // One order for one set, so that taking a code out and putting it back is the same rulebook again.
    const rule = original.carriers[carrier].find((item) => same(item.then, next.carriers[carrier][at].then));
    const first = rule?.when[index]?.[operator] ?? [];
    const order = [...first, ...Object.values(original.classes).flat(), input];
    given[operator].sort((one, other) => order.indexOf(one) - order.indexOf(other));
  }
  return { book: next, field: given.field === "class" ? "class_code" : given.field };
}
