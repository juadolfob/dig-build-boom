//! Stamps each build with its time so players can tell which version they are running.
fn main() {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    println!("cargo:rustc-env=WEBSPADES_BUILD={secs}");
    println!("cargo:rerun-if-changed=src");
}
