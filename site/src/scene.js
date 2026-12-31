// The elevation: an office building of 1930, the room that moves out of it on rails, and the requests that keep
// arriving meanwhile. Drawn from numbers, once wide and once narrow; the build writes both into the page.

const round = (value) => Math.round(value * 10) / 10;
const line = (x1, y1, x2, y2, kind = "") => `<path${kind && ` class="${kind}"`} d="M${round(x1)} ${round(y1)}L${round(x2)} ${round(y2)}"/>`;

export const STATES = ["legacy", "shadow", "canary", "service"];

export const SHAPES = {
  wide: { width: 1240, height: 206, building: 40, bays: 7, bay: 40, room: 66 },
  narrow: { width: 375, height: 192, building: 10, bays: 4, bay: 27, room: 44 },
};

const GROUND = 160;

export function layout(name) {
  const shape = SHAPES[name];
  const small = name === "narrow";
  const wide = shape.bays * shape.bay;
  const ground = small ? 146 : GROUND;
  const right = shape.building + wide;
  const top = ground - (small ? 106 : 134);
  const stops = [right - shape.room - 6];
  const last = shape.width - shape.room - (small ? 14 : 70);
  const first = right + (small ? 16 : 90);
  for (let i = 0; i < 3; i += 1) stops.push(first + ((last - first) * i) / 2);
  return { ...shape, small, wide, ground, right, top, stops, tall: small ? 31 : 43, pole: { x: small ? right + 62 : (right + shape.width) / 2 - 60, y: small ? 22 : 24 } };
}

function facade({ building: x, bay, bays, wide, top, ground, small, room, tall }) {
  const out = [];
  const base = tall + 5; // the ground floor is as high as the room that leaves it
  const high = (ground - top - base) / 3;
  out.push(`<rect class="wall" x="${x}" y="${top}" width="${wide}" height="${ground - top}"/>`);
  // Courses of brick, broken off where a draughtsman would stop.
  for (let y = top + 5, i = 0; y < ground - 2; y += small ? 5 : 4.4, i += 1) {
    const from = x + ((i * 37) % 11) * (wide / 40);
    out.push(line(from, y, from + wide * (0.12 + ((i * 7) % 5) * 0.05), y, "course"), line(x + wide - 4 - ((i * 23) % 9) * (wide / 60), y, x + wide, y, "course"));
  }
  out.push(`<path class="stone" d="M${x - 8} ${top}h${wide + 16}l-5 -7h${-(wide + 6)}z"/>`);
  out.push(`<rect class="stone" x="${x + 6}" y="${top - 13}" width="${wide - 12}" height="6"/>`);
  for (let i = 0; i < bays * 3; i += 1) out.push(line(x + 4 + (i * wide) / (bays * 3), top + 1, x + 4 + (i * wide) / (bays * 3), top + 5));
  out.push(`<rect class="stone" x="${x - 3}" y="${round(ground - base - 3)}" width="${wide + 6}" height="4"/>`);
  for (let floor = 0; floor < 4; floor += 1) {
    const tallness = floor === 3 ? base : high;
    for (let b = 0; b < bays; b += 1) {
      const wx = x + b * bay + bay * 0.25;
      const wy = top + floor * high + tallness * 0.24;
      const ww = bay * 0.5;
      const wh = tallness * (floor === 3 ? 0.5 : 0.56);
      if (floor === 3 && wx + ww > x + wide - room - 8) continue;
      if (floor === 3 && b === 1) {
        out.push(`<path class="door" d="M${round(wx - 2)} ${ground}V${round(wy - 2)}h${round(ww + 4)}V${ground}M${round(wx + ww / 2)} ${ground}V${round(wy + 5)}M${round(wx - 2)} ${round(wy + 5)}h${round(ww + 4)}"/>`);
        continue;
      }
      out.push(`<rect class="${(floor * 5 + b * 3) % 4 === 0 ? "lit" : "pane"}" x="${round(wx)}" y="${round(wy)}" width="${round(ww)}" height="${round(wh)}"/>`);
      out.push(line(wx, wy + wh / 2, wx + ww, wy + wh / 2), line(wx + ww / 2, wy, wx + ww / 2, wy + wh));
      if (!small) out.push(line(wx - 2, wy + wh + 2.5, wx + ww + 2, wy + wh + 2.5, "heavy"));
    }
  }
  return out.join("");
}

function rails({ width, ground, stops, room, small, tall }) {
  const from = stops[0] - 4;
  const to = stops[3] + room + (small ? 8 : 24);
  const ties = [];
  for (let x = from + 6; x < to; x += small ? 13 : 17) ties.push(`<rect class="tie" x="${round(x)}" y="${ground + 4}" width="${small ? 7 : 9}" height="5"/>`);
  return `${ties.join("")}<path class="rail" d="M${from} ${ground + 2}H${to}"/><path class="earth" d="M-600 ${ground + 11}H${width + 600}"/>` +
    `<path class="footing" d="M${stops[3] - 6} ${ground + 11}v7h${room + 12}v-7"/><rect class="planned" x="${stops[3]}" y="${ground - tall}" width="${room}" height="${tall - 1}"/>`;
}

function movingRoom({ room, tall, ground, small }) {
  const pane = room / (small ? 3.4 : 4);
  const panes = [0.16, 0.6].map((at) => `<rect class="lit" x="${round(room * at)}" y="${round(-tall + 11)}" width="${round(pane)}" height="${round(tall * 0.42)}"/>`);
  const rollers = [0.14, 0.38, 0.62, 0.86].map((at) => `<circle class="roller" cx="${round(room * at)}" cy="-3" r="${small ? 2.4 : 3.2}"/>`);
  return `<g class="room" transform="translate(0 ${ground})"><rect class="wall" y="${-tall}" width="${room}" height="${tall - 7}"/>` +
    `<rect class="stone" x="-3" y="${-tall - 4}" width="${room + 6}" height="5"/>${panes.join("")}<path class="heavy" d="M-3 -7H${room + 3}"/>${rollers.join("")}</g>`;
}

// One measured line along the rails, with the four places where the room can stand.
function measures({ stops, room, ground, small, height }) {
  const y = ground + 25;
  const words = STATES.map((state, i) => {
    const x = round(stops[i] + room / 2);
    return `<path class="tick" d="M${x} ${ground + 13}V${y + 4}m-4 0l8 -8"/><text class="stop" data-stop="${state}" x="${x}" y="${height - 2}">${state}</text>`;
  });
  return `<path class="measure" d="M${round(stops[0] + room / 2 - 8)} ${y}H${round(stops[3] + room / 2 + 8)}"/>${words.join("")}`;
}

function pole({ pole: { x, y }, ground, small }) {
  const arm = small ? 12 : 20;
  const cups = [-1, -0.4, 0.4, 1].map((at) => `<path class="heavy" d="M${round(x + at * arm)} ${y}v-5"/>`);
  return `<path class="post" d="M${x} ${ground + 10}V${y - 10}"/><path class="post thin" d="M${x - arm - 3} ${y}h${2 * arm + 6}"/>${cups.join("")}`;
}

export function drawScene(name) {
  const at = layout(name);
  const slot = `<rect class="gap" x="${at.stops[0]}" y="${at.ground - at.tall}" width="${at.room}" height="${at.tall}"/>`;
  return `<svg class="scene ${name}" viewBox="0 0 ${at.width} ${at.height}" aria-hidden="true" focusable="false">` +
    `${pole(at)}${facade(at)}${slot}${rails(at)}${measures(at)}<path class="wire old"/><path class="wire new"/>${movingRoom(at)}<g class="traffic"></g></svg>`;
}

const curve = (from, to, sag) => (t) => {
  const mid = { x: (from.x + to.x) / 2, y: Math.max(from.y, to.y) * 0.4 + Math.min(from.y, to.y) * 0.6 + sag };
  const u = 1 - t;
  return { x: u * u * from.x + 2 * u * t * mid.x + t * t * to.x, y: u * u * from.y + 2 * u * t * mid.y + t * t * to.y, mid };
};

// Moves the room and lets the requests run along the wires. One request in ten asks the room in the canary.
export class Scene {
  constructor(svg, name, still) {
    this.at = layout(name);
    this.still = still;
    this.svg = svg;
    this.room = svg.querySelector(".room");
    this.old = svg.querySelector(".wire.old");
    this.new = svg.querySelector(".wire.new");
    this.traffic = svg.querySelector(".traffic");
    this.x = this.at.stops[0];
    this.dots = [];
    this.waiting = [];
    this.show(0);
  }

  show(state) {
    this.state = state;
    this.goal = this.at.stops[state];
    if (this.still.matches) this.x = this.goal;
    this.svg.dataset.state = STATES[state];
    for (const word of this.svg.querySelectorAll(".stop")) word.classList.toggle("now", word.dataset.stop === STATES[state]);
    this.draw();
    this.run();
  }

  // `shown` are pairs of outcomes that both sides really gave.
  send(shown) {
    if (this.still.matches) return;
    shown.forEach((pair, i) => this.waiting.push({ pair, new: this.state === 1 || (this.state === 2 && i % 10 === 0) || this.state === 3, old: this.state < 3 }));
    this.waiting.splice(0, Math.max(0, this.waiting.length - 24));
    this.run();
  }

  draw() {
    const { ground, tall, room, pole, building, wide, top } = this.at;
    this.room.setAttribute("transform", `translate(${round(this.x)} ${ground})`);
    this.toOld = curve(pole, { x: building + wide - 16, y: top - 6 }, 26);
    this.toNew = curve(pole, { x: this.x + room / 2, y: ground - tall - 4 }, 18);
    for (const [path, way] of [[this.old, this.toOld], [this.new, this.toNew]]) {
      const stop = way(1);
      path.setAttribute("d", `M${pole.x} ${pole.y}Q${round(stop.mid.x)} ${round(stop.mid.y)} ${round(stop.x)} ${round(stop.y)}`);
    }
  }

  run() {
    if (this.frame) return;
    this.last = undefined;
    const step = (now) => {
      const passed = Math.min(now - (this.last ?? now), 50);
      this.last = now;
      const far = this.goal - this.x;
      if (Math.abs(far) > 0.3) this.x += Math.sign(far) * Math.min(Math.abs(far), (passed / 1000) * (60 + Math.abs(far) * 1.6));
      else this.x = this.goal;
      this.draw();
      this.next = (this.next ?? 0) - passed;
      if (this.waiting.length && this.next <= 0) {
        this.launch(this.waiting.shift());
        this.next = 110;
      }
      this.dots = this.dots.filter((dot) => {
        dot.t += passed / 900;
        if (dot.t >= 1) {
          dot.node.remove();
          return false;
        }
        const { x, y } = dot.way()(dot.t);
        dot.node.setAttribute("transform", `translate(${round(x)} ${round(y)})`);
        return true;
      });
      this.frame = this.x !== this.goal || this.dots.length || this.waiting.length ? requestAnimationFrame(step) : undefined;
    };
    this.frame = requestAnimationFrame(step);
  }

  launch(request) {
    const add = (way, kind) => {
      const node = document.createElementNS("http://www.w3.org/2000/svg", "path");
      node.setAttribute("class", `slip ${kind}`);
      node.setAttribute("d", this.at.small ? "M-3 -4h6v8h-6z" : "M-4 -5.5h8v11h-8zM-2 -2.5h4M-2 0h4M-2 2.5h2.5");
      this.traffic.append(node);
      this.dots.push({ t: 0, node, way });
    };
    if (request.old) add(() => this.toOld, "to-old");
    if (request.new) add(() => this.toNew, this.state === 1 ? "copy" : "to-new");
  }
}
