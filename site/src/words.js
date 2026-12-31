// Names and sentences. Used by the build, which writes the readable page, and by the page itself.

export const CARRIERS = {
  velloway: { name: "Velloway Insurance", wants: "offices, software, clean shops, a few trades" },
  larkmoor: { name: "Larkmoor Mutual", wants: "food, shops, beauty salons, offices" },
};

export const LINES = { bop: "business owner's policy", gl: "general liability", wc: "workers' compensation", auto: "commercial auto" };

// Titles of the 2022 edition, shortened. The 2017 codes are named by what they were.
export const CLASSES = {
  541110: "law office", 541511: "custom programming", 513210: "software publisher", 449210: "electronics shop", 455219: "general merchandise", 456110: "pharmacy",
  458110: "clothing shop", 459991: "tobacco and e-cigarettes", 459999: "other small shop", 457110: "gas station with shop",
  722511: "restaurant", 722410: "bar", 812112: "beauty salon", 238220: "plumbing and heating",
  unknown: "a code nobody knows",
  "2017-453998": "small shop, old code", "2017-511210": "software publisher, old code", "2017-447110": "gas station, old code",
};

export const FIELDS = {
  carrier: "Carrier", line: "Cover", state: "State", class_code: "Business class", class: "Business class", kind: "Kind",
  quoted_on: "Day of the quote", effective_on: "Policy starts", revenue: "Yearly revenue", employees: "Employees",
  loss_count_3y: "Losses, last 3 years", loss_total_3y: "Sum of those losses",
};

// The same fields inside a sentence.
export const SUBJECTS = {
  line: "cover", state: "state", class: "business class", class_code: "business class", kind: "kind", quoted_on: "day of the quote", effective_on: "first day of the policy",
  revenue: "yearly revenue", employees: "number of employees", loss_count_3y: "number of losses in 3 years", loss_total_3y: "sum of losses in 3 years",
};

export const MONEY = new Set(["revenue", "loss_total_3y"]);

export const OUTCOMES = {
  accept: { word: "accept", mark: "yes", says: "The carrier wants it" },
  refer: { word: "refer", mark: "wait", says: "Wanted, but a person looks first" },
  decline: { word: "decline", mark: "no", says: "The carrier does not want it" },
  not_offered: { word: "not offered", mark: "no", says: "Not sold here" },
  needs_answer: { word: "ask", mark: "ask", says: "One question is open" },
};

export const COMPARISONS = { above: "above", at_least: "at least", below: "below", at_most: "at most" };
export const SIGNS = { above: ">", at_least: "≥", below: "<", at_most: "≤" };

// Two values are the same if only the order of their keys differs.
const sorted = (_, item) => (item && typeof item === "object" && !Array.isArray(item) ? Object.fromEntries(Object.entries(item).sort(([a], [b]) => (a < b ? -1 : 1))) : item);
export const same = (a, b) => JSON.stringify(a, sorted) === JSON.stringify(b, sorted);

export const number = (value) => value.toLocaleString("en-US");
export const plural = (count, one, many = `${one}s`) => `${number(count)} ${count === 1 ? one : many}`;
export const seconds = (ms) => (ms < 1000 ? `${Math.round(ms)} ms` : `${(ms / 1000).toFixed(1)} s`);

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
export function date(iso) {
  const [year, month, day] = iso.split("-").map(Number);
  return `${day} ${MONTHS[month - 1]} ${year}`;
}

export function className(code) {
  return CLASSES[code] ?? CLASSES[code.replace(/^2022-/, "")] ?? code;
}

// The applicant in a sentence: "an electronics shop", "a small shop with an old class code".
export function someone(code) {
  if (code === "unknown") return "a business with a class code that nobody knows";
  const [name, old] = className(code).replace(/^other /, "").split(", ");
  const whole = /(office|shop|station|publisher|pharmacy|restaurant|bar|salon)$/.test(name) ? name : `${name} business`;
  return `${/^[aeiou]/.test(whole) ? "an" : "a"} ${whole}${old ? " with an old class code" : ""}`;
}

// 9605991746565409862989738800565771968000 as 9.6 × 10³⁹
export function huge(digits) {
  const power = String(digits.length - 1).replace(/\d/g, (digit) => "⁰¹²³⁴⁵⁶⁷⁸⁹"[digit]);
  return `${(Number(digits.slice(0, 4)) / 1000).toFixed(1)}\u00a0×\u00a010${power}`;
}

export function value(field, raw) {
  if (raw === null) return "did not say";
  if (field.endsWith("_on")) return date(raw);
  if (field === "carrier") return CARRIERS[raw].name;
  if (field === "line") return LINES[raw];
  if (field === "kind") return raw.replace("_", " ");
  if (field === "class_code") return `${raw}, ${className(raw)}`;
  if (typeof raw === "number") return MONEY.has(field) ? `$${number(raw)}` : number(raw);
  return String(raw);
}

const YES = new Set(["accept", "refer"]);
const NO = new Set(["decline", "not_offered"]);

// Who pays for a changed answer. `left` marks the case that nobody would ever hear of.
export function consequence(before, after) {
  if (YES.has(before) && NO.has(after)) {
    return {
      left: true, title: "A wrong no",
      text: "Today this applicant is wanted. With the new rules they are turned away, and that is the last anybody hears of it: nobody complains about a quote they never saw.",
    };
  }
  if (NO.has(before) && YES.has(after)) {
    return {
      title: "A yes that nobody decided",
      text: "Today the carrier says no to this applicant. With the new rules it would insure them, and learn of it with the first claim.",
    };
  }
  if (before === "accept" && after === "refer") {
    return { title: "A yes becomes a wait", text: "Today this applicant gets a quote at once. With the new rules a person has to look first, and somebody else may quote faster." };
  }
  if (before === "refer" && after === "accept") {
    return { title: "Nobody looks any more", text: "Today a person at the carrier reads this application. With the new rules it goes through unread, and the carrier takes the risk." };
  }
  if (after === "needs_answer" && before !== "needs_answer") {
    return { title: "One more question", text: "Today this applicant gets an answer. With the new rules they get a question instead, and some will not come back to answer it." };
  }
  if (before === "needs_answer" && NO.has(after)) {
    return {
      left: true, title: "A no without asking",
      text: "Today this applicant is asked. With the new rules they are turned away before they could say it, and nobody would hear of it.",
    };
  }
  if (before === "needs_answer" && YES.has(after)) {
    return { title: "A gap that nobody asks about", text: "Today a missing answer is asked for. With the new rules the application passes without it." };
  }
  if (before === "needs_answer") return { title: "Another question", text: "Both sides ask, but not for the same thing." };
  return {
    title: "A different no",
    text: "“We do not sell that here” is not the same as “no”. A declined application can go to a carrier for what others refused; the other answer does not count as a refusal.",
  };
}

const OLD_NO = {
  left: true, title: "The wrong no is the old one",
  text: "Today this applicant is turned away and leaves without a word: nobody complains about a quote they never saw. So nobody ever reported it. With the new rules they are wanted.",
};

// The planted mistakes, by their number in docs/insurance.md. `button` says what one click changes.
export const PRESETS = {
  5: { button: "Exactly $5,000,000", fields: ["revenue"], title: "A no without a word", note: "The carrier's rule says “below 5,000,000”, and the old code lets exactly 5,000,000 pass." },
  3: { button: "Software publishers", fields: ["class_code"], ...OLD_NO, note: "The carrier wants software publishers. The old code turns them away, because its list still has their code of 2017." },
  12: { button: "Florida on 1 January", fields: ["quoted_on"], ...OLD_NO, note: "Velloway opens in Florida for policies that start in 2027. The old code looks at the day of the quote instead, so whoever asks in December is told that it is not sold there." },
  6: { button: "Whole dollars", fields: ["revenue"], note: "The old code cuts revenue to whole thousands before it compares. So 5,000,999 still counts as 5,000." },
  1: { button: "The split class code", fields: ["class_code"], note: "One class code of 2017 became three in 2022, and one of the three is tobacco. The old code picks one of them. The right answer is a question." },
};

export function escape(text) {
  return String(text).replace(/[&<>"]/g, (sign) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[sign]);
}

export const mark = (outcome) => `<svg class="mark ${OUTCOMES[outcome].mark}" aria-hidden="true"><use href="#mark-${OUTCOMES[outcome].mark}"/></svg>`;
