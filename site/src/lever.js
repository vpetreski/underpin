// The lever: a cast-iron quadrant with four notches. Drawn here, moved by the page. It can be pulled with a finger
// or a mouse; the two buttons below it do the same.
import { STATES } from "./scene.js";

const PIVOT = { x: 180, y: 214 };
export const ANGLES = [-51, -17, 17, 51];
const at = (angle, radius) => {
  const turn = (angle * Math.PI) / 180;
  return [Math.round((PIVOT.x + Math.sin(turn) * radius) * 10) / 10, Math.round((PIVOT.y - Math.cos(turn) * radius) * 10) / 10];
};
const arc = (from, to, radius, flag = 1) => `${at(from, radius).join(" ")}A${radius} ${radius} 0 0 ${flag} ${at(to, radius).join(" ")}`;

export function drawLever() {
  const [outer, inner] = [122, 100];
  const [a, b] = [-64, 64];
  const teeth = ANGLES.map((angle) => `<path class="notch" d="M${at(angle - 4.4, outer + 1).join(" ")}L${at(angle - 3.4, outer - 13).join(" ")}L${at(angle + 3.4, outer - 13).join(" ")}L${at(angle + 4.4, outer + 1).join(" ")}Z"/>`);
  const bolts = [-60, -34, 0, 34, 60].map((angle) => `<circle class="rivet" cx="${at(angle, 106)[0]}" cy="${at(angle, 106)[1]}" r="2.6"/>`);
  const words = STATES.map((state, i) => `<text class="stop" data-stop="${state}" data-to="${i}" x="${at(ANGLES[i], 195)[0]}" y="${at(ANGLES[i], 195)[1] + (i % 3 ? 14 : 2)}">${state}</text>`);
  return `<svg class="lever" viewBox="0 12 360 238" aria-hidden="true" focusable="false">` +
    `<path class="iron" d="M${arc(a, b, outer)}L${arc(b, a, inner, 0)}Z"/>` +
    `<path class="iron" d="M${at(a + 6, 102).join(" ")}L${PIVOT.x - 22} ${PIVOT.y + 6}h44L${at(b - 6, 102).join(" ")}l-9 -5L${PIVOT.x + 12} ${PIVOT.y - 12}h-24L${at(a + 6, 102)[0] + 9} ${at(a + 6, 102)[1] - 5}Z"/>` +
    `<path class="iron" d="M${PIVOT.x - 96} ${PIVOT.y + 34}v-10q0 -6 6 -6h36l18 -20h72l18 20h36q6 0 6 6v10z"/>${teeth.join("")}${bolts.join("")}${words.join("")}` +
    `<g class="bar"><path class="stopper" d="M-9 -30h18v32l-9 8l-9 -8z"/><path class="cross" d="M-4.5 -20l9 9m0 -9l-9 9"/></g>` +
    `<g class="arm"><path class="shaft" d="M-8 4L-5 -118h10L8 4Z"/><path class="grip" d="M-9 -118q-3 -28 0 -48q9 -9 18 0q3 20 0 48z"/><path class="shine" d="M-4 -124q-1.500 -18 0 -36"/><path class="shaft" d="M-13 -115h26v7h-26z"/><path class="pawl" d="M-4 -107h8v-10h-8z"/></g>` +
    `<circle class="hub" cx="${PIVOT.x}" cy="${PIVOT.y}" r="17"/><circle class="rivet" cx="${PIVOT.x}" cy="${PIVOT.y}" r="5"/></svg>`;
}

export class Lever {
  // `pull(direction)` asks for one step and says whether it was made.
  constructor(svg, still, pull) {
    Object.assign(this, { svg, still, pull, state: 0, angle: ANGLES[0] });
    this.arm = svg.querySelector(".arm");
    this.bar = svg.querySelector(".bar");
    this.turn(this.angle);
    svg.addEventListener("pointerdown", (event) => this.grab(event));
    svg.addEventListener("pointermove", (event) => this.drag(event));
    for (const end of ["pointerup", "pointercancel"]) svg.addEventListener(end, () => this.release());
  }

  turn(angle) {
    this.angle = angle;
    this.arm.setAttribute("transform", `translate(${PIVOT.x} ${PIVOT.y}) rotate(${angle})`);
  }

  show(state, free) {
    this.state = state;
    this.svg.classList.toggle("locked", !free && state < 3);
    const gate = state < 3 ? (ANGLES[state] + ANGLES[state + 1]) / 2 : ANGLES[3];
    this.bar.setAttribute("transform", `translate(${at(gate, 124).join(" ")}) rotate(${gate})`);
    for (const word of this.svg.querySelectorAll(".stop")) word.classList.toggle("now", word.dataset.stop === STATES[state]);
    this.glide(ANGLES[state]);
  }

  // A pull against the lock: a little give, then back.
  strain() {
    this.svg.classList.remove("strained");
    this.svg.getBoundingClientRect();
    this.svg.classList.add("strained");
    if (this.still.matches) return;
    this.turn(ANGLES[this.state] + (this.state < 3 ? 6 : 0));
    this.glide(ANGLES[this.state]);
  }

  glide(goal) {
    cancelAnimationFrame(this.frame);
    if (this.still.matches) return this.turn(goal);
    const step = () => {
      const far = goal - this.angle;
      this.turn(Math.abs(far) < 0.2 ? goal : this.angle + far * 0.16);
      if (this.angle !== goal) this.frame = requestAnimationFrame(step);
    };
    this.frame = requestAnimationFrame(step);
  }

  pointer(event) {
    const box = this.svg.getBoundingClientRect();
    const x = ((event.clientX - box.left) / box.width) * 360 - PIVOT.x;
    const y = PIVOT.y - (12 + ((event.clientY - box.top) / box.height) * 238);
    return { angle: (Math.atan2(x, Math.max(y, 1)) * 180) / Math.PI, far: Math.hypot(x, y) };
  }

  grab(event) {
    const { angle, far } = this.pointer(event);
    if (far < 45 || far > 215) return;
    this.held = true;
    this.moved = false;
    this.from = angle;
    this.svg.setPointerCapture(event.pointerId);
  }

  drag(event) {
    if (!this.held) return;
    const { angle } = this.pointer(event);
    if (Math.abs(angle - this.from) > 3) this.moved = true;
    if (!this.moved) return;
    cancelAnimationFrame(this.frame);
    const locked = this.svg.classList.contains("locked");
    const furthest = locked ? ANGLES[this.state] + 9 : ANGLES[3] + 3;
    this.turn(Math.min(Math.max(angle, ANGLES[0] - 3), furthest));
    this.asked = angle;
  }

  release() {
    if (!this.held) return;
    this.held = false;
    const wanted = this.moved ? this.asked : this.from;
    const near = ANGLES.map((angle) => Math.abs(angle - wanted)).reduce((best, far, i, all) => (far < all[best] ? i : best), 0);
    const pulled = this.moved && near === this.state && Math.abs(wanted - ANGLES[this.state]) > 8;
    const direction = Math.sign(near - this.state) || (pulled ? Math.sign(wanted - ANGLES[this.state]) : 0);
    if (!direction || !this.pull(direction)) this.glide(ANGLES[this.state]);
  }
}
