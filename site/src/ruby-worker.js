// The page's end of the worker: one call after the other, each with a time limit. A call that is too slow ends the
// worker. The next one starts a new worker with the module that is already compiled, so it needs no network for Ruby.
import { RUBY } from "./ruby.js";

export class TooSlow extends Error {}

export class RubyWorker {
  constructor(limit, onProgress) {
    Object.assign(this, { limit, onProgress, count: 0, last: Promise.resolve() });
  }

  start() {
    this.ready ??= this.open().catch((error) => {
      this.close();
      throw error;
    });
    return this.ready;
  }

  open() {
    this.worker = new Worker(new URL("./worker.js", import.meta.url), { type: "module" });
    this.waiting = new Map();
    const failed = (event) => this.fail(new Error(event.message || "The worker did not start."));
    this.worker.onerror = failed;
    this.worker.onmessageerror = failed;
    this.worker.onmessage = ({ data }) => {
      if (data.progress !== undefined) return this.onProgress(data.progress);
      if (data.module) return void (this.module = data.module);
      const call = this.waiting.get(data.id);
      this.waiting.delete(data.id);
      if (data.error) call?.reject(new Error(data.error));
      else call?.resolve(data.result);
    };
    return this.post("start", [{ ...RUBY, ruby: new URL("./ruby.json", import.meta.url).href, module: this.module }]);
  }

  post(call, args) {
    const id = ++this.count;
    return new Promise((resolve, reject) => {
      this.waiting.set(id, { resolve, reject });
      this.worker.postMessage({ id, call, args });
    });
  }

  fail(error) {
    const waiting = this.waiting;
    this.close();
    for (const call of waiting?.values() ?? []) call.reject(error);
  }

  close() {
    this.worker?.terminate();
    this.worker = this.ready = undefined;
    this.waiting = new Map();
  }

  // The clock starts when the call before it is done.
  ask(call, ...args) {
    const turn = this.last.then(async () => {
      await this.start();
      let clock;
      const late = new Promise((_, reject) => {
        clock = setTimeout(() => reject(new TooSlow()), this.limit);
      });
      try {
        return await Promise.race([this.post(call, args), late]);
      } catch (error) {
        if (error instanceof TooSlow) this.fail(error);
        throw error;
      } finally {
        clearTimeout(clock);
      }
    });
    this.last = turn.catch(() => {});
    return turn;
  }
}
