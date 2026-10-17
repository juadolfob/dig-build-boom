// Chunk meshing worker: loads the same wasm module and calls its mesher.
import init, { mesh_chunk_bytes } from "./webspades_client.js";

const queue = [];
let ready = false;

function handle(buffer) {
  const out = mesh_chunk_bytes(new Uint8Array(buffer));
  postMessage(out.buffer, [out.buffer]);
}

self.onmessage = (e) => (ready ? handle(e.data) : queue.push(e.data));

await init();
ready = true;
for (const b of queue.splice(0)) handle(b);
