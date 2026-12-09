// Runs herdr-app/mods/wb-prefix/main.js outside the app: the gpui-kit, gpui-base
// and herdr modules are stubs that record every call, the scenario file says what
// focused(), spaces(), exec() and hc() answer and which keys are pressed.
// Usage: node wb_prefix_harness.mjs <stage dir with main.js and bindings.js> <scenario.json>
// Prints {"calls": [...], "all": bool, "repeat": bool} as JSON.
import { mkdirSync, writeFileSync, readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const [stage, scenarioPath] = process.argv.slice(2);
const scenario = JSON.parse(readFileSync(scenarioPath, "utf8"));
const calls = [];
globalThis.__wb = { scenario, calls };

const chain = () => new Proxy(function () {}, { get: (_t, p) => (p === "then" ? undefined : () => proxy), apply: () => proxy });
const proxy = chain();
const modules = {
  "gpui-kit": `export class View {} ; export const div = () => globalThis.__chain;`,
  "gpui-base": `export const v_flex = () => globalThis.__chain; export const h_flex = () => globalThis.__chain;`,
  "herdr": `
    const s = () => globalThis.__wb.scenario, log = (...a) => globalThis.__wb.calls.push(a);
    export const focused = () => s().focused ?? null;
    export const spaces = () => s().spaces ?? [];
    export const settings = () => s().settings ?? { font_size: 14 };
    export const theme = () => ({});
    export const props = () => ({ overlay: "ov1" });
    export const nextCommand = () => new Promise(() => {});
    export const run = (c, a) => { log("run", c, a); };
    export const notify = (n) => { log("notify", n); };
    export const openOverlay = (spec) => { log("openOverlay", spec); return "ov2"; };
    export const closeOverlay = (id) => { log("closeOverlay", id); };
    export const exec = async (c, a, o) => { log("exec", c, a, o); const r = s().exec ?? { code: 1, stdout: "", stderr: "" }; if (r.reject) throw new Error("unreachable"); return r; };
    export const hc = async (a) => { log("hc", a); return s().hc ?? { code: 0, stdout: '{"address":"t9"}', stderr: "" }; };
  `,
};
globalThis.__chain = proxy;
for (const [name, source] of Object.entries(modules)) {
  mkdirSync(`${stage}/node_modules/${name}`, { recursive: true });
  writeFileSync(`${stage}/node_modules/${name}/package.json`, JSON.stringify({ name, type: "module", main: "index.js" }));
  writeFileSync(`${stage}/node_modules/${name}/index.js`, source);
}
const store = new Map(Object.entries(scenario.localStorage ?? {}));
Object.defineProperty(globalThis, "localStorage", { configurable: true, writable: true,
  value: { getItem: (k) => store.get(k) ?? null, setItem: (k, v) => store.set(k, String(v)), removeItem: (k) => store.delete(k) } });

const { default: WbPrefix } = await import(pathToFileURL(`${stage}/main.js`).href);
const cx = { focus_handle: () => ({ focus() {} }), spawn: (fn) => { fn(cx).catch((e) => calls.push(["error", String(e)])); },
             timer: { after: (ms, fn) => calls.push(["timer", ms]) }, notify() {}, stop_propagation() {} };
const view = new WbPrefix();
view.init({}, cx);
const settle = () => new Promise((r) => setTimeout(r, 30));
for (const press of scenario.keys ?? []) {
  const e = typeof press === "string" ? { key: press } : press;
  e.modifiers ??= {}; if (e.key_char === undefined && e.key.length === 1) e.key_char = e.key;
  view.key(e, cx);
  await settle();
}
console.log(JSON.stringify({ calls, all: view.all, repeat: view.repeat, localStorage: Object.fromEntries(store) }));
