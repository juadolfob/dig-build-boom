//! Runs chunk meshing off the main thread: worker threads natively, Web Workers in the browser.

use std::collections::BTreeSet;

use webspades_sim::coords::ChunkPos;
use webspades_sim::{BlockPos, World};

use crate::mesh::{ChunkMesh, Neighbourhood};

/// Schedules meshing jobs, never more than one in flight per chunk.
#[derive(Debug)]
pub struct Mesher {
    backend: Backend,
    in_flight: BTreeSet<ChunkPos>,
    /// Changed again while a job was in flight: re-mesh when it returns.
    again: BTreeSet<ChunkPos>,
}

impl Mesher {
    pub fn new() -> Self {
        Self {
            backend: Backend::new(),
            in_flight: BTreeSet::new(),
            again: BTreeSet::new(),
        }
    }

    pub fn request(
        &mut self,
        world: &World,
        chunks: impl IntoIterator<Item = ChunkPos>,
        damage: &dyn Fn(BlockPos) -> u8,
    ) {
        for pos in chunks {
            if self.in_flight.contains(&pos) {
                self.again.insert(pos);
            } else {
                self.in_flight.insert(pos);
                self.backend
                    .submit(Neighbourhood::gather_damaged(world, pos, damage));
            }
        }
    }

    /// Finished meshes. Chunks that changed while meshing are queued again.
    pub fn finished(
        &mut self,
        world: &World,
        damage: &dyn Fn(BlockPos) -> u8,
    ) -> Vec<(ChunkPos, ChunkMesh)> {
        let done = self.backend.poll();
        let mut redo = Vec::new();
        for (pos, _) in &done {
            self.in_flight.remove(pos);
            if self.again.remove(pos) {
                redo.push(*pos);
            }
        }
        self.request(world, redo, damage);
        done
    }

    pub fn pending(&self) -> usize {
        self.in_flight.len()
    }

    pub fn clear(&mut self) {
        self.again.clear();
        // In-flight results still arrive; they are harmless and get dropped by the caller.
        self.in_flight.clear();
    }
}

impl Default for Mesher {
    fn default() -> Self {
        Self::new()
    }
}

#[cfg(not(target_arch = "wasm32"))]
#[derive(Debug)]
struct Backend {
    jobs: std::sync::mpsc::Sender<Neighbourhood>,
    results: std::sync::mpsc::Receiver<(ChunkPos, ChunkMesh)>,
}

#[cfg(not(target_arch = "wasm32"))]
impl Backend {
    fn new() -> Self {
        use std::sync::{Arc, Mutex, mpsc};
        let (jobs, job_rx) = mpsc::channel::<Neighbourhood>();
        let (result_tx, results) = mpsc::channel();
        let job_rx = Arc::new(Mutex::new(job_rx));
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().saturating_sub(1).clamp(1, 4))
            .unwrap_or(2);
        for _ in 0..threads {
            let job_rx = job_rx.clone();
            let result_tx = result_tx.clone();
            std::thread::spawn(move || {
                loop {
                    let job = match job_rx.lock() {
                        Ok(rx) => rx.recv(),
                        Err(_) => return,
                    };
                    let Ok(n) = job else { return };
                    if result_tx.send((n.chunk, crate::mesh::mesh(&n))).is_err() {
                        return;
                    }
                }
            });
        }
        Self { jobs, results }
    }

    fn submit(&self, n: Neighbourhood) {
        let _ = self.jobs.send(n);
    }

    fn poll(&self) -> Vec<(ChunkPos, ChunkMesh)> {
        self.results.try_iter().collect()
    }
}

#[cfg(target_arch = "wasm32")]
struct Backend {
    pool: crate::web::glue::MeshPool,
    results: std::rc::Rc<std::cell::RefCell<Vec<Vec<u8>>>>,
    _on_result: wasm_bindgen::closure::Closure<dyn FnMut(js_sys::Uint8Array)>,
}

#[cfg(target_arch = "wasm32")]
impl std::fmt::Debug for Backend {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("WebWorkerMesher")
    }
}

#[cfg(target_arch = "wasm32")]
impl Backend {
    fn new() -> Self {
        use wasm_bindgen::JsCast;
        let results = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
        let sink = results.clone();
        let on_result = wasm_bindgen::closure::Closure::<dyn FnMut(js_sys::Uint8Array)>::new(
            move |bytes: js_sys::Uint8Array| sink.borrow_mut().push(bytes.to_vec()),
        );
        let workers = web_sys::window()
            .map(|w| w.navigator().hardware_concurrency() as u32)
            .unwrap_or(2)
            .saturating_sub(1)
            .clamp(1, 3);
        let pool = crate::web::glue::MeshPool::new(workers, on_result.as_ref().unchecked_ref());
        Self {
            pool,
            results,
            _on_result: on_result,
        }
    }

    fn submit(&self, n: Neighbourhood) {
        self.pool.submit(&n.to_bytes());
    }

    fn poll(&self) -> Vec<(ChunkPos, ChunkMesh)> {
        std::mem::take(&mut *self.results.borrow_mut())
            .into_iter()
            .filter_map(|bytes| {
                let int = |i: usize| -> Option<i32> {
                    Some(i32::from_le_bytes(bytes.get(i..i + 4)?.try_into().ok()?))
                };
                let pos = ChunkPos::new(int(0)?, int(4)?, int(8)?);
                Some((pos, ChunkMesh::from_bytes(bytes.get(12..)?)?))
            })
            .collect()
    }
}
