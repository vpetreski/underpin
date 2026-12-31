// Ruby in a Web Worker: loads ruby.wasm once, puts the repository's Ruby files into its file system and answers
// messages. The page stops a proof that runs too long by ending this worker, so nothing here has to be interruptible.
import { RubyVM } from "./vendor/ruby-wasm-wasi/vm.js";
import { WASI, File, Directory, OpenFile, PreopenDirectory } from "./vendor/browser_wasi_shim/index.js";

let vm;

// Counts the bytes as they arrive. The size is that of the unpacked file, which is what a stream hands out.
function counted(reader, first, size) {
  let loaded = 0;
  const body = new ReadableStream({
    async pull(controller) {
      const { done, value } = first ? { value: first } : await reader.read();
      first = undefined;
      if (done) return controller.close();
      loaded += value.byteLength;
      postMessage({ progress: Math.min(loaded / size, 1) });
      controller.enqueue(value);
    },
  });
  return new Response(body, { headers: { "content-type": "application/wasm" } });
}

// The packed file is unpacked by the browser if the server names the encoding. A server that does not would hand out
// bytes that are no WebAssembly; then the unpacked file is taken.
async function ruby({ packed, raw, size }) {
  for (const url of [packed, raw]) {
    const reader = (await fetched(url)).body.getReader();
    const { value } = await reader.read().catch(() => ({}));
    if (value?.[0] === 0 && value[1] === 0x61) return WebAssembly.compileStreaming(counted(reader, value, size));
    reader.cancel().catch(() => {});
  }
  throw new Error("The file with Ruby is damaged.");
}

async function fetched(url) {
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url} answered ${response.status}`);
  return response;
}

function folder(files) {
  const root = new Map();
  for (const [path, text] of Object.entries(files)) {
    const parts = path.split("/");
    const name = parts.pop();
    let place = root;
    for (const part of parts) {
      if (!place.has(part)) place.set(part, new Directory(new Map()));
      place = place.get(part).contents;
    }
    place.set(name, new File(new TextEncoder().encode(text)));
  }
  return root;
}

async function start(from) {
  const [compiled, files] = await Promise.all([from.module ?? ruby(from), fetched(from.ruby).then((response) => response.json())]);
  postMessage({ module: compiled });
  const none = () => new OpenFile(new File([]));
  const wasi = new WASI([], [], [none(), none(), none(), new PreopenDirectory("/desk", folder(files.files))], { debug: false });
  ({ vm } = await RubyVM.instantiateModule({ module: compiled, wasip1: wasi }));
  vm.eval(`$LOAD_PATH.unshift("/desk/ruby"); require "/desk/ruby/desk"; DESK = Desk.new(${literal(files.cut)}); nil`);
  return { ruby: vm.eval("RUBY_VERSION").toString() };
}

// A value as Ruby source. Text is plain ASCII without quotes, backslashes or interpolation, or it is refused.
function literal(value) {
  if (value === null) return "nil";
  if (value === true || value === false) return String(value);
  if (Number.isSafeInteger(value)) return String(value);
  if (typeof value === "string" && /^[A-Za-z0-9_ .,:;-]*$/.test(value)) return `"${value}"`;
  if (Array.isArray(value)) return `[${value.map(literal).join(",")}]`;
  if (value && Object.getPrototypeOf(value) === Object.prototype) {
    return `{${Object.entries(value).map(([key, item]) => `${literal(key)}=>${literal(item)}`).join(",")}}`;
  }
  throw new TypeError("this value cannot be handed to Ruby");
}

function ask(method, args) {
  const began = performance.now();
  const answer = JSON.parse(vm.eval(`Desk.answer { DESK.${method}(${args.map(literal).join(",")}) }`).toString());
  return { ...answer, ms: performance.now() - began };
}

const CALLS = new Set(["prove", "section", "traffic", "bound"]);

onmessage = async ({ data }) => {
  try {
    const result = data.call === "start" ? await start(data.args[0]) : CALLS.has(data.call) ? ask(data.call, data.args) : null;
    postMessage({ id: data.id, result });
  } catch (error) {
    postMessage({ id: data.id, error: String(error?.message ?? error) });
  }
};
