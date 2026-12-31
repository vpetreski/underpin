// Builds the static page into dist/: node build.mjs
//
// Everything the page loads has the hash of its content in its path, so it can be kept for a year. The rules and the
// old method are written into the HTML here, so that they can be read before Ruby has loaded, or without it.
import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";
import { brotliCompressSync, constants } from "node:zlib";
import { drawLever } from "./src/lever.js";
import { renderRules } from "./src/rules.js";
import { drawScene } from "./src/scene.js";
import { CARRIERS, PRESETS, escape } from "./src/words.js";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const modules = join(here, "node_modules");
const out = join(here, "dist");

// CRuby 4.1.0 without the standard library, from the npm package @ruby/4.1-wasm-wasi 2.11.1.
const RUBY = { version: "4.1.0", sha256: "7ae0a3d1ac0f41410ebe3d6cb17df890e598be837c2110a7cf3e99f751a08685" };

const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");
const text = (...path) => readFileSync(join(...path), "utf8");
const files = (folder) => readdirSync(folder, { recursive: true, withFileTypes: true }).filter((entry) => entry.isFile()).map((entry) => join(entry.parentPath, entry.name)).sort();

function rubyWasm() {
  const raw = readFileSync(join(modules, "@ruby/4.1-wasm-wasi/dist/ruby.wasm"));
  if (sha256(raw) !== RUBY.sha256) throw new Error(`ruby.wasm is not the pinned one: ${sha256(raw)}`);
  const cache = join(modules, ".cache", `ruby-${RUBY.sha256}.br`);
  if (!existsSync(cache)) {
    mkdirSync(dirname(cache), { recursive: true });
    const params = { [constants.BROTLI_PARAM_QUALITY]: 11, [constants.BROTLI_PARAM_LGWIN]: 24, [constants.BROTLI_PARAM_SIZE_HINT]: raw.length };
    writeFileSync(cache, brotliCompressSync(raw, { params }));
  }
  return { raw, packed: readFileSync(cache) };
}

// The Ruby files as the page's file system sees them.
function rubyFiles() {
  const found = { "legacy.rb": text(here, "cut/legacy.rb") };
  const core = text(root, "prover/lib/underpin/core.rb");
  for (const name of ["core", ...[...core.matchAll(/^require_relative "(\w+)"$/gm)].map((match) => match[1])]) {
    found[`prover/underpin/${name}.rb`] = text(root, `prover/lib/underpin/${name}.rb`);
  }
  for (const name of ["evaluator", "inputs"]) found[`appetite/${name}.rb`] = text(root, `appetite/lib/appetite/${name}.rb`);
  for (const file of files(join(here, "ruby"))) found[`ruby/${relative(join(here, "ruby"), file)}`] = text(file);
  return found;
}

function highlighted(code) {
  const token = /(#.*$)|("[^"]*")|(:[a-z_0-9]+\b|\b[a-z_]+:(?= ))|\b(\d[\d_]*)\b|\b(def|end|return|if|unless|case|when|then|else|class|module|private|raise|nil|true|false)\b|\b([A-Z][A-Za-z_]+)\b/gm;
  const kinds = ["comment", "string", "symbol", "number", "keyword", "constant"];
  let done = 0;
  let html = "";
  for (const match of code.matchAll(token)) {
    const kind = kinds[match.slice(1).findIndex((part) => part !== undefined)];
    html += `${escape(code.slice(done, match.index))}<i class="${kind}">${escape(match[0])}</i>`;
    done = match.index + match[0].length;
  }
  return html + escape(code.slice(done));
}

const outdent = (code) => {
  const least = Math.min(...code.split("\n").filter((row) => row.trim()).map((row) => row.match(/^ */)[0].length));
  return code.split("\n").map((row) => row.slice(least)).join("\n");
};

// One line of code is one element, with the reason of the answer it gives, so that the page can point at it.
function rows(code) {
  return outdent(code).split("\n").map((row) => {
    const reason = row.match(/(?:not_offered|decline|refer)\(:(\w+)\)|ask\(:\w+(?:, :(\w+))?\)|^\s+(accept)$/);
    const name = reason && (reason[1] ?? reason[2] ?? (reason[3] ? "within_appetite" : "answer_missing"));
    const asked = row.match(/ask\(:(\w+)/)?.[1];
    return `<span class="row"${name ? ` data-reason="${name}"${asked ? ` data-asks="${asked}"` : ""}` : ""}>${highlighted(row) || " "}</span>`;
  }).join("");
}

function oldMethod(carrier, source) {
  const method = (name) => source.match(new RegExp(`(?:^ +#.*\\n)*^ {6}def ${name.replace("?", "\\?")}\\b[\\s\\S]*?^ {6}end$`, "m"))[0];
  const body = method(carrier);
  const constants = new Map([...source.matchAll(/^ {4}([A-Z_]+) = [\s\S]*?(?=\n {4}[A-Z]|\n\n)/gm)].map((match) => [match[1], outdent(match[0])]));
  const above = [...new Set(body.match(/\b[A-Z_]+\b/g))].filter((name) => constants.has(name)).map((name) => constants.get(name)).join("\n");
  return `<div data-carrier="${carrier}"${carrier === "velloway" ? "" : " hidden"}><pre tabindex="0" aria-label="The old method for ${CARRIERS[carrier].name}"><code>${rows(body)}</code></pre>` +
    `<details><summary>Its constants</summary><pre tabindex="0" aria-label="Constants"><code>${highlighted(above)}</code></pre></details></div>`;
}

function page(assets, cut) {
  const legacy = text(here, "cut/legacy.rb");
  const carriers = Object.keys(cut.rulebook.carriers);
  const states = cut.schema.find((field) => field.name === "state").values;
  const words = ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];
  const parts = {
    assets,
    "scene-wide": drawScene("wide"), "scene-narrow": drawScene("narrow"), lever: drawLever(), ruby: RUBY.version,
    presets: cut.presets.map(({ number }) => `<button type="button" class="slip" data-preset="${number}" aria-pressed="false" disabled>${PRESETS[number].button}</button>`).join(""),
    carriers: carriers.map((name, i) => `<label><input type="radio" name="carrier" value="${name}"${i ? "" : " checked"}> <span><b>${CARRIERS[name].name}</b> <small>${CARRIERS[name].wants}</small></span></label>`).join(""),
    old: `${carriers.map((name) => oldMethod(name, legacy)).join("")}<details><summary>The whole file that was traced</summary><pre tabindex="0" aria-label="The whole cut file"><code>${highlighted(legacy)}</code></pre></details>`,
    rules: carriers.map((name, i) => `<div data-carrier="${name}"${i ? " hidden" : ""}>${renderRules(name, cut.rulebook, cut.rulebook, states)}</div>`).join(""),
    cut: `${words[carriers.length]} of ${words[cut.whole.carriers]} carriers, ${words[states.length]} of ${words[cut.whole.states]} states and ${cut.schema.find((field) => field.name === "class_code").values.length} of ${cut.whole.class_codes} class codes`,
  };
  const html = text(here, "src/index.html").replace(/\{\{([\w-]+)\}\}/g, (_, name) => parts[name] ?? (() => { throw new Error(`nothing for ${name}`); })());
  // A page that is loaded without scripts must not offer a control that does nothing.
  return html.replace(/(<(?:input|select|button)\b(?![^>]*\bdisabled\b)[^>]*)>/g, "$1 disabled>");
}

function licences() {
  const of = (title, ...path) => `${title}\n${"=".repeat(title.length)}\n\n${text(modules, ...path)}\n`;
  return [
    of("Ruby and ruby.wasm", "@ruby/4.1-wasm-wasi/dist/LICENSE"), of("Notices of ruby.wasm", "@ruby/4.1-wasm-wasi/dist/NOTICE"),
    of("browser_wasi_shim", "@bjorn3/browser_wasi_shim/LICENSE-MIT"), of("Staatliches", "@fontsource/staatliches/LICENSE"), of("Signika", "@fontsource-variable/signika/LICENSE"),
  ].join("\n");
}

const cut = JSON.parse(text(here, "cut/cut.json"));
const wasm = rubyWasm();
const name = `ruby-${RUBY.sha256.slice(0, 12)}`;

rmSync(out, { recursive: true, force: true });
const staged = join(out, "staged");
mkdirSync(staged, { recursive: true });
for (const file of files(join(here, "src")).filter((path) => !path.endsWith("index.html"))) cpSync(file, join(staged, relative(join(here, "src"), file)));
for (const file of ["vm.js", "binding.js", "bindgen/legacy/rb-abi-guest.js", "bindgen/legacy/rb-js-abi-host.js", "bindgen/legacy/intrinsics.js"]) {
  cpSync(join(modules, "@ruby/wasm-wasi/dist/esm", file), join(staged, "vendor/ruby-wasm-wasi", file));
}
for (const file of files(join(modules, "@bjorn3/browser_wasi_shim/dist")).filter((path) => path.endsWith(".js"))) {
  cpSync(file, join(staged, "vendor/browser_wasi_shim", relative(join(modules, "@bjorn3/browser_wasi_shim/dist"), file)));
}
cpSync(join(modules, "@fontsource/staatliches/files/staatliches-latin-400-normal.woff2"), join(staged, "staatliches.woff2"));
cpSync(join(modules, "@fontsource-variable/signika/files/signika-latin-wght-normal.woff2"), join(staged, "signika.woff2"));
writeFileSync(join(staged, "licences.txt"), licences());
writeFileSync(join(staged, "ruby.json"), JSON.stringify({ files: rubyFiles(), cut }));
writeFileSync(join(staged, "ruby.js"), `// Written by build.mjs.\nexport const RUBY = ${JSON.stringify({ packed: `/${name}.br.wasm`, raw: `/${name}.wasm`, size: wasm.raw.length, packedSize: wasm.packed.length })};\nexport const CUT = ${JSON.stringify(cut)};\n`);

const version = sha256(files(staged).map((file) => `${relative(staged, file)} ${sha256(readFileSync(file))}`).join("\n")).slice(0, 12);
cpSync(staged, join(out, "a", version), { recursive: true });
rmSync(staged, { recursive: true });
writeFileSync(join(out, `${name}.br.wasm`), wasm.packed);
writeFileSync(join(out, `${name}.wasm`), wasm.raw);
writeFileSync(join(out, "index.html"), page(`/a/${version}`, cut));
writeFileSync(join(out, "robots.txt"), "User-agent: *\nAllow: /\n");
cpSync(join(here, "vercel.json"), join(out, "vercel.json"));
console.log(`dist/ is ready: assets ${version}, Ruby ${(wasm.packed.length / 1e6).toFixed(2)} MB packed`);
