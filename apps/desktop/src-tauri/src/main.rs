// Hide the console window on Windows release builds.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    #[cfg(target_os = "linux")]
    cap_glibc_arenas();
    blurt_desktop_lib::run()
}

/// glibc gives each new arena a heap as large as its (dynamically grown) mmap threshold — 128 MiB on the
/// Debian 13 box in issue #151. A long-running desktop app that churns short-lived threads ends up holding
/// hundreds of those. Cap them before the first allocation so the worst case stays bounded even if a burst
/// gets past the queue limits in `watcher` and `tray`. Linux/glibc only; no effect elsewhere.
#[cfg(target_os = "linux")]
fn cap_glibc_arenas() {
    const M_MMAP_DYNAMIC: libc::c_int = -19; // glibc mallopt code, absent from the libc crate
    unsafe {
        libc::mallopt(libc::M_MMAP_THRESHOLD, 16 * 1024 * 1024);
        libc::mallopt(M_MMAP_DYNAMIC, 0); // freeze it: no silent growth to 64 MiB
        libc::mallopt(libc::M_ARENA_MAX, 8);
        libc::mallopt(libc::M_TOP_PAD, 64 * 1024);
    }
}
