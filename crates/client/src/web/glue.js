// Browser glue for the WebSpades client: APIs that are newer than web-sys's stable bindings.

// ---- WebSocket ---------------------------------------------------------------------------------

export function ws_attach(ws, onMessage, onClose) {
  ws._queue = [];
  ws.onopen = () => { for (const b of ws._queue) ws.send(b); ws._queue = []; };
  ws.onmessage = (e) => onMessage(new Uint8Array(e.data));
  ws.onclose = (e) => onClose(e.reason || `connection closed (code ${e.code})`);
  ws.onerror = () => {};
}

export function ws_queue(ws, bytes) {
  if (ws.readyState === WebSocket.CONNECTING) ws._queue.push(bytes.slice());
}

// ---- WebTransport ------------------------------------------------------------------------------

export class WtHandle {
  constructor() { this.writer = null; this.pending = []; this.transport = null; this.closed = false; }
  send(bytes) {
    const framed = new Uint8Array(4 + bytes.length);
    new DataView(framed.buffer).setUint32(0, bytes.length, true);
    framed.set(bytes, 4);
    if (this.writer) this.writer.write(framed).catch(() => {});
    else this.pending.push(framed);
  }
  close() { this.closed = true; try { this.transport && this.transport.close(); } catch (_) {} }
}

export function wt_connect(url, certHashHex, onMessage, onClose) {
  const handle = new WtHandle();
  (async () => {
    if (typeof WebTransport === "undefined") throw new Error("this browser does not support WebTransport");
    const options = {};
    if (certHashHex) {
      const value = new Uint8Array(certHashHex.match(/../g).map((h) => parseInt(h, 16)));
      options.serverCertificateHashes = [{ algorithm: "sha-256", value }];
    }
    const transport = new WebTransport(url, options);
    handle.transport = transport;
    await transport.ready;
    const stream = await transport.createBidirectionalStream();
    handle.writer = stream.writable.getWriter();
    for (const f of handle.pending) handle.writer.write(f).catch(() => {});
    handle.pending = [];
    const reader = stream.readable.getReader();
    let buf = new Uint8Array(0);
    for (;;) {
      const { value, done } = await reader.read();
      if (done) break;
      const merged = new Uint8Array(buf.length + value.length);
      merged.set(buf); merged.set(value, buf.length); buf = merged;
      while (buf.length >= 4) {
        const len = new DataView(buf.buffer, buf.byteOffset).getUint32(0, true);
        if (buf.length < 4 + len) break;
        onMessage(buf.slice(4, 4 + len));
        buf = buf.slice(4 + len);
      }
    }
    onClose("connection closed");
  })().catch((e) => { if (!handle.closed) onClose(String(e && e.message || e)); });
  return handle;
}

// ---- Keyboard lock, fullscreen, leave confirmation ---------------------------------------------

/// Enter fullscreen and lock the keyboard (Chromium only). Resolves to true if shortcuts are locked.
export async function enter_fullscreen_and_lock(canvas) {
  try {
    if (!document.fullscreenElement) await (canvas.requestFullscreen ? canvas.requestFullscreen() : Promise.reject());
  } catch (_) { return false; }
  try {
    if (navigator.keyboard && navigator.keyboard.lock) { await navigator.keyboard.lock(); return true; }
  } catch (_) {}
  return false;
}

export function keyboard_lock_supported() {
  return !!(navigator.keyboard && navigator.keyboard.lock);
}

export function is_fullscreen() { return !!document.fullscreenElement; }

let leaveGuard = null;
export function set_leave_guard(on) {
  if (on && !leaveGuard) {
    leaveGuard = (e) => { e.preventDefault(); e.returnValue = ""; return ""; };
    window.addEventListener("beforeunload", leaveGuard);
  } else if (!on && leaveGuard) {
    window.removeEventListener("beforeunload", leaveGuard);
    leaveGuard = null;
  }
}

// ---- Settings storage --------------------------------------------------------------------------

/// Returns the stored string, "" when empty, or null when storage is unavailable.
export function storage_get(key) {
  try { return window.localStorage.getItem(key) ?? ""; } catch (_) { return null; }
}

export function storage_set(key, value) {
  try { window.localStorage.setItem(key, value); return true; } catch (_) { return false; }
}

// ---- Version reload ----------------------------------------------------------------------------

/// Reload once for a given server version; returns false if we already reloaded for it.
export function reload_once_for(version) {
  const key = "webspades.reloaded-for";
  try {
    if (sessionStorage.getItem(key) === String(version)) return false;
    sessionStorage.setItem(key, String(version));
  } catch (_) { return false; }
  location.reload();
  return true;
}

// ---- Map cache: Origin Private File System, falling back to IndexedDB -------------------------

async function opfsDir() {
  if (!navigator.storage || !navigator.storage.getDirectory) return null;
  const root = await navigator.storage.getDirectory();
  return root.getDirectoryHandle("maps", { create: true });
}

function idb() {
  return new Promise((resolve, reject) => {
    const req = indexedDB.open("webspades", 1);
    req.onupgradeneeded = () => req.result.createObjectStore("maps");
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
}

function idbRequest(mode, fn) {
  return idb().then((db) => new Promise((resolve, reject) => {
    const tx = db.transaction("maps", mode);
    const req = fn(tx.objectStore("maps"));
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  }));
}

/// Resolves to a Uint8Array or null.
export async function cache_get(hash) {
  try {
    const dir = await opfsDir();
    if (dir) {
      const file = await (await dir.getFileHandle(`${hash}.wsmap`)).getFile();
      return new Uint8Array(await file.arrayBuffer());
    }
  } catch (_) { /* not cached in OPFS, or OPFS unavailable */ }
  try {
    const value = await idbRequest("readonly", (s) => s.get(hash));
    return value ? new Uint8Array(value) : null;
  } catch (_) { return null; }
}

export async function cache_put(hash, bytes) {
  try {
    const dir = await opfsDir();
    if (dir) {
      const w = await (await dir.getFileHandle(`${hash}.wsmap`, { create: true })).createWritable();
      await w.write(bytes); await w.close();
      return true;
    }
  } catch (_) { /* fall back */ }
  try { await idbRequest("readwrite", (s) => s.put(bytes.slice().buffer, hash)); return true; }
  catch (_) { return false; }
}

// ---- Mesh workers ------------------------------------------------------------------------------

export class MeshPool {
  constructor(count, onResult) {
    this.workers = [];
    this.next = 0;
    for (let i = 0; i < count; i++) {
      const build = new URL(import.meta.url).searchParams.get("v") || "";
      const w = new Worker(new URL(`./mesh-worker.js?v=${build}`, document.baseURI), { type: "module" });
      w.onmessage = (e) => onResult(new Uint8Array(e.data));
      w.onerror = (e) => console.error("mesh worker error", e);
      this.workers.push(w);
    }
  }
  submit(bytes) {
    const w = this.workers[this.next++ % this.workers.length];
    const copy = bytes.slice();
    w.postMessage(copy.buffer, [copy.buffer]);
  }
}

export function pointer_locked() { return !!document.pointerLockElement; }

export function show_fatal(message) {
  const el = document.getElementById("fatal");
  if (el) { el.textContent = message; el.style.display = "block"; }
  else { alert(message); }
}
