// The section: one applicant, one field over its whole range, the old answer above the new one. The locking bar
// passes only where both halves match, so a difference is seen as the place where it is stuck.
import { MONEY, OUTCOMES, SUBJECTS, className, date, escape, mark, number } from "./words.js";

const limit = (field, value) => (field.endsWith("_on") ? date(value) : MONEY.has(field) ? `$${number(value)}` : number(value));

function range(field, part, lowest, highest) {
  if (part.from === null) return "did not say";
  if (typeof part.from === "string" && !field.endsWith("_on")) return part.from;
  if (part.from === part.to) return `exactly ${limit(field, part.from)}`;
  if (part.from === lowest) return `up to ${limit(field, part.to)}`;
  if (part.to === highest) return `from ${limit(field, part.from)}`;
  return `${limit(field, part.from)} to ${limit(field, part.to)}`;
}

function cell(part, side) {
  const outcome = part[side];
  return `<span class="half ${side} ${OUTCOMES[outcome].mark}">${mark(outcome)}<span>${OUTCOMES[outcome].word}</span></span>`;
}

export function renderSection({ field, parts }) {
  const finite = typeof parts[0].from === "string" && !field.endsWith("_on");
  const shown = finite ? grouped(parts) : parts.filter((part) => part.from !== null || !part.same);
  const present = parts.filter((part) => part.from !== null);
  const [lowest, highest] = [present[0]?.from, present.at(-1)?.to];
  // A window around the applicant: what is left and right of them, not the whole range.
  const at = shown.findIndex((part) => part.here);
  const first = Math.max(0, Math.min(at - 1, shown.length - 3));
  const near = finite || shown.length <= 3 ? shown : shown.slice(first, first + 3);
  const more = shown.filter((part) => !part.same && !near.includes(part)).length;
  const columns = near.map((part) => {
    const words = finite ? part.words : range(field, part, lowest, highest);
    return `<div class="part${part.same ? "" : " apart"}${part.here ? " here" : ""}">${cell(part, "old")}<span class="joint" aria-hidden="true"></span>${cell(part, "new")}<span class="range">${escape(words)}</span></div>`;
  });
  return `<p class="caption"><span>Section through <b>${SUBJECTS[field]}</b></span><span class="scale">not to scale</span></p>` +
    `<div class="strip"><span class="side">old</span><span class="side new">new</span>${columns.join("")}</div>${more ? `<p class="more">Further on they differ in ${more === 1 ? "one more place" : `${more} more places`}.</p>` : ""}`;
}

// States and classes have no order. Those that differ come first, at most two by name; the rest is put together
// by its pair of answers.
function grouped(parts) {
  const name = (part) => (part.from.length > 2 ? className(part.from) : part.from);
  const named = parts.filter((part) => !part.same).sort((a, b) => b.here - a.here).slice(0, 2);
  const groups = new Map();
  for (const part of parts.filter((item) => !named.includes(item))) {
    const pair = `${part.old} ${part.new} ${part.same}`;
    groups.set(pair, [...(groups.get(pair) ?? []), part]);
  }
  const others = [...groups.values()].sort((a, b) => a[0].same - b[0].same);
  return [
    ...named.map((part) => ({ ...part, words: name(part) })),
    ...others.map((group) => ({ ...group[0], here: group.some((part) => part.here), words: group.length === 1 ? name(group[0]) : `${group.length} others` })),
  ];
}
