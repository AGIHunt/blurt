//! Keeping up with the files (contracts K1 / K2 / K4): `notify` watches every store (`<project>/.blurt`, the inbox
//! store), `projects.json` and `jobs/`.
//! * a store change → `index.py update <paths>` (debounced 300 ms), `index://changed`, and the review documents' poll
//!   cache is invalidated;
//! * `projects.json` → the stores to watch are recomputed, `projects://changed`;
//! * `jobs/` → the changed jobs are folded again (debounced 100 ms), `jobs://changed [Job]`, and K4's reminders.
//!
//! Reads fire inotify events too (`IN_OPEN` / `IN_CLOSE_NOWRITE` arrive as `Access` events): the fold drops
//! them before routing, so handling an event can never re-trigger the watcher through its own file reads. A
//! watching-side failure (queue overflow, lost watch) sets off one cooldown-bounded full rescan instead of
//! letting the index silently go stale.
//!
//! Startup: `items.py migrate --all` (v1 / v2 sessions → Markdown, silent), `index.py scan`, `jobs.py gc`.
//!
//! Windows: a project's store is polled (once a second), not watched. ReadDirectoryChangesW keeps a handle open on
//! `<project>\.blurt`, and Windows refuses to rename or move a folder while anything under it is open — the user
//! couldn't rename their own repo while Blurt ran (dogfood WW33). Blurt's own folders (the inbox store, `jobs/`,
//! `projects.json`) keep the native watcher.

use std::collections::{BTreeSet, HashMap};
use std::path::{Path, PathBuf};
use std::sync::mpsc::{sync_channel, RecvTimeoutError};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use notify::{RecursiveMode, Watcher};
use serde_json::{json, Value};
use tauri::{AppHandle, Emitter, Manager};

use crate::projects::Registry;
use crate::{island, items, jobs, paths, scripts, AppState};

const STORE_DEBOUNCE: Duration = Duration::from_millis(300);
const JOBS_DEBOUNCE: Duration = Duration::from_millis(100);

#[derive(Default)]
pub struct WatchState {
    watcher: Mutex<Option<notify::RecommendedWatcher>>,
    /// Windows: the project stores (see the module doc)
    poll: Mutex<Option<notify::PollWatcher>>,
    stores: Mutex<Vec<PathBuf>>,
    /// last folded state of every job seen (for K4's transitions)
    jobs: Mutex<HashMap<String, Value>>,
}

/// What a changed path means for the index: an item file, a session dir, or nothing (noise).
pub fn index_target(stores: &[PathBuf], p: &Path) -> Option<PathBuf> {
    let store = stores.iter().filter(|s| p.starts_with(s)).max_by_key(|s| s.components().count())?;
    let rel = p.strip_prefix(store).ok()?;
    let mut comps = rel.components().map(|c| c.as_os_str().to_string_lossy().into_owned());
    let first = comps.next()?;
    let name = p.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
    if name.ends_with(".tmp") || name.ends_with(".lock") || name == ".DS_Store" || name.starts_with(".#") {
        return None;
    }
    match first.as_str() {
        "items" => (rel.components().count() == 2 && name.ends_with(".md")).then(|| p.to_path_buf()),
        "sessions" => {
            let session = comps.next()?;
            if comps.next().as_deref() == Some("live") {
                return None; // live audio while recording
            }
            Some(store.join("sessions").join(session))
        }
        _ => None,
    }
}

/// A store the native watcher would lock: a project's `.blurt` on Windows (not Blurt's own inbox store).
fn polled(store: &Path) -> bool {
    cfg!(windows) && store != paths::inbox_store() && !store.starts_with(paths::blurt_home())
}

/// How many inotify events may wait for the store loop. Bounded on purpose (issue #151): the unbounded
/// `mpsc::channel` let bursts of config/index writes pile up as Events and `PathBuf`s, growing glibc arenas by
/// 128 MiB at a time. A full queue now back-pressures notify's inotify thread; the events stay in the kernel.
const EVENT_QUEUE: usize = 512;

/// How long to wait after a watching-side failure before rescanning, so a persistent error can't turn into a
/// scan loop.
const RESCAN_COOLDOWN: Duration = Duration::from_secs(60);

/// Pull up to `cap` queued events out and fold them. Capped so a burst that outlasts the queue still reaches
/// the debounced flushes below instead of starving them (issue #151's starvation).
fn drain(
    rx: &std::sync::mpsc::Receiver<notify::Result<notify::Event>>,
    cap: usize,
    mut fold: impl FnMut(notify::Event),
) {
    for _ in 0..cap {
        match rx.try_recv() {
            Ok(Ok(ev)) => fold(ev),
            _ => break,
        }
    }
}

/// Whether this event kind means "something changed". Reading a watched file fires inotify events too
/// (notify forwards `IN_OPEN` / `IN_CLOSE_NOWRITE` as `Access` events): folding them made the handlers re-read
/// the very files they were reacting to, which fired the same events again — a self-feeding loop that ran one
/// core flat and grew an unbounded buffer at ~17 MB/min (issue #151). Real writes still arrive as `Modify`
/// events and as `Access(Close(Write))`.
fn reacts(kind: &notify::EventKind) -> bool {
    match kind {
        notify::EventKind::Access(notify::event::AccessKind::Close(notify::event::AccessMode::Write)) => true,
        notify::EventKind::Access(_) => false,
        _ => true,
    }
}

/// What a path that survived the event gate asks for. Pure (no app, no disk) so the routing rules stay
/// unit-testable — the read-event guard above is only as good as its wiring into the router.
#[derive(Debug, PartialEq, Eq)]
enum Action {
    /// a project's folder was renamed, moved or deleted: it shows as missing at once
    Stores,
    /// projects.json changed: recompute the watched stores, refresh the island and tray
    Projects,
    /// a job file changed: fold it again (debounced)
    Job(PathBuf),
    /// an item or session changed: re-index it (debounced)
    Store(PathBuf),
}

/// Which watched location this path belongs to.
fn route(stores: &[PathBuf], projects_file: &Path, jobs_dir: &Path, p: &Path) -> Option<Action> {
    if stores.iter().any(|s| s == p) {
        Some(Action::Stores)
    } else if p == projects_file {
        Some(Action::Projects)
    } else if p.parent() == Some(jobs_dir) {
        Some(Action::Job(p.to_path_buf()))
    } else {
        index_target(stores, p).map(Action::Store)
    }
}

/// The whole decision the fold makes for one event — the event gate (`reacts`) applied BEFORE the router, and
/// a store path that still exists ignored (the `Stores` branch is for a folder that vanished). Kept apart from
/// the app work so a regression that re-feeds the watcher its own reads is caught by a test, not by a leak.
fn fold_decision(
    kind: &notify::EventKind,
    stores: &[PathBuf],
    projects_file: &Path,
    jobs_dir: &Path,
    paths: &[PathBuf],
    is_dir: impl Fn(&Path) -> bool,
) -> Vec<Action> {
    if !reacts(kind) {
        return Vec::new();
    }
    paths
        .iter()
        .filter_map(|p| match route(stores, projects_file, jobs_dir, p) {
            Some(Action::Stores) if is_dir(p) => None,
            a => a,
        })
        .collect()
}

/// Add a path to a debounced bucket. The flush deadline is the first pending path's arrival, not the latest:
/// stamping on every event let a steady stream keep the flush forever out of reach while the bucket grew
/// (issue #151).
fn note_pending(bucket: &mut BTreeSet<PathBuf>, at: &mut Instant, p: PathBuf) {
    if bucket.is_empty() {
        *at = Instant::now();
    }
    bucket.insert(p);
}

/// Fold one watcher event into the debounced work. Kept separate so a whole burst can be drained before the
/// (slow) script run — the state read then is the newest one, and the queue does not grow behind a busy worker.
fn fold_event(
    app: &AppHandle,
    ev: notify::Event,
    store_paths: &mut BTreeSet<PathBuf>,
    job_paths: &mut BTreeSet<PathBuf>,
    store_at: &mut Instant,
    jobs_at: &mut Instant,
) {
    if !reacts(&ev.kind) {
        return;
    }
    let stores = app.state::<WatchState>().stores.lock().unwrap().clone();
    let projects_file = paths::projects_file();
    let jobs_dir = paths::jobs_dir();
    for action in fold_decision(&ev.kind, &stores, &projects_file, &jobs_dir, &ev.paths, Path::is_dir) {
        match action {
            Action::Stores => {
                refresh(app);
                let _ = app.emit("projects://changed", json!({}));
            }
            Action::Projects => {
                refresh(app);
                let _ = app.emit("projects://changed", json!({}));
                island::refresh(app);
            }
            Action::Job(p) => note_pending(job_paths, jobs_at, p),
            Action::Store(t) => note_pending(store_paths, store_at, t),
        }
    }
}

pub fn start(app: &AppHandle) {
    let (tx, rx) = sync_channel::<notify::Result<notify::Event>>(EVENT_QUEUE);
    if cfg!(windows) {
        let cfg = notify::Config::default().with_poll_interval(Duration::from_secs(1));
        let poll_tx = tx.clone();
        match notify::PollWatcher::new(move |ev| { let _ = poll_tx.send(ev); }, cfg) {
            Ok(p) => *app.state::<WatchState>().poll.lock().unwrap() = Some(p),
            Err(e) => eprintln!("blurt: polling the project stores unavailable: {e}; project folders will be watched natively and can't be renamed while Blurt runs"),
        }
    }
    let mut watcher = match notify::recommended_watcher(move |ev| {
        let _ = tx.send(ev); // blocks while the queue is full, instead of growing without bound
    }) {
        Ok(w) => w,
        Err(e) => {
            eprintln!("blurt: file watching unavailable: {e}");
            return;
        }
    };
    let home = paths::blurt_home();
    let _ = std::fs::create_dir_all(paths::jobs_dir());
    let _ = watcher.watch(&home, RecursiveMode::NonRecursive);
    let _ = watcher.watch(&paths::jobs_dir(), RecursiveMode::NonRecursive);
    {
        let ws = app.state::<WatchState>();
        *ws.watcher.lock().unwrap() = Some(watcher);
        *ws.jobs.lock().unwrap() = jobs::list(false, 300).into_iter().filter_map(|j| Some((j["id"].as_str()?.to_string(), j))).collect();
    }
    refresh(app);
    let app = app.clone();
    std::thread::spawn(move || {
        let (mut store_paths, mut job_paths): (BTreeSet<PathBuf>, BTreeSet<PathBuf>) = Default::default();
        let (mut store_at, mut jobs_at) = (Instant::now(), Instant::now());
        let (mut rescan, mut last_rescan) = (false, None::<Instant>);
        loop {
            // The whole tick runs under catch_unwind: a panic here (a poisoned lock, say) would end the thread
            // while the watcher stays registered — file watching would die silently, every later event dropped
            // on the floor by the `let _ = tx.send` on the watching side.
            let tick = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| -> bool {
                match rx.recv_timeout(Duration::from_millis(50)) {
                    Ok(Ok(ev)) => fold_event(&app, ev, &mut store_paths, &mut job_paths, &mut store_at, &mut jobs_at),
                    Ok(Err(e)) => {
                        // the watching side failed (inotify queue overflow, a lost watch): without a rescan the
                        // index silently goes stale from here on
                        eprintln!("blurt: file watcher error: {e}");
                        rescan = true;
                    }
                    Err(RecvTimeoutError::Timeout) => {}
                    Err(RecvTimeoutError::Disconnected) => return false,
                }
                // Drain the rest of the burst before doing any work: an `index.py update` can take seconds, and
                // leaving its backlog queued is what grew the Event/PathBuf buffers (issue #151).
                drain(&rx, EVENT_QUEUE, |ev| fold_event(&app, ev, &mut store_paths, &mut job_paths, &mut store_at, &mut jobs_at));
                if !job_paths.is_empty() && jobs_at.elapsed() >= JOBS_DEBOUNCE {
                    let changed: Vec<PathBuf> = std::mem::take(&mut job_paths).into_iter().collect();
                    jobs_changed(&app, &changed);
                }
                if !store_paths.is_empty() && store_at.elapsed() >= STORE_DEBOUNCE {
                    let dirs: Vec<PathBuf> = std::mem::take(&mut store_paths).into_iter().collect();
                    update(&app, &dirs);
                }
                true
            }));
            match tick {
                Ok(false) => break, // the watcher is gone (shutdown)
                Ok(true) => {
                    // after a watching-side failure, rebuild rather than hope the missed events turn up
                    if rescan && last_rescan.is_none_or(|t| t.elapsed() >= RESCAN_COOLDOWN) {
                        rescan = false;
                        last_rescan = Some(Instant::now());
                        initial_scan(&app);
                    }
                }
                Err(_) => {
                    eprintln!("blurt: watcher loop panicked; carrying on");
                    std::thread::sleep(Duration::from_millis(500));
                }
            }
        }
    });
}

/// How many folded jobs to remember for K4's transitions.
const KNOWN_JOBS_CAP: usize = 2_000;

fn jobs_changed(app: &AppHandle, changed: &[PathBuf]) {
    let ids = jobs::changed_ids(changed);
    let now: Vec<Value> = ids.iter().filter_map(|id| jobs::load(id)).collect();
    if now.is_empty() {
        return;
    }
    let notices = {
        let ws = app.state::<WatchState>();
        let mut known = ws.jobs.lock().unwrap();
        // a job we never saw before is a new one of this run: compare against its first state
        for j in &now {
            let id = j["id"].as_str().unwrap_or("").to_string();
            known.entry(id).or_insert_with(|| json!({"id": j["id"], "type": j["type"], "state": "queued"}));
        }
        let n = jobs::transitions(&known, &now);
        for j in &now {
            known.insert(j["id"].as_str().unwrap_or("").to_string(), j.clone());
        }
        // The map would otherwise keep every job ever seen for the life of the process. Ids are unique per
        // run, so dropping entries outside this change set can only re-seed their first state later, never
        // mis-compare.
        if known.len() > KNOWN_JOBS_CAP {
            let live: std::collections::HashSet<&str> = now.iter().filter_map(|j| j["id"].as_str()).collect();
            known.retain(|id, _| live.contains(id.as_str()));
        }
        n
    };
    let _ = app.emit("jobs://changed", &now);
    island::notices(app, notices);
}

/// Watch the current stores (after startup and whenever projects.json changes), and let the asset protocol serve them.
pub fn refresh(app: &AppHandle) {
    let mut new = Registry::load().stores();
    new.retain(|s| s.is_dir() || s == &paths::inbox_store());
    let _ = std::fs::create_dir_all(paths::inbox_store());
    let ws = app.state::<WatchState>();
    let mut old = ws.stores.lock().unwrap();
    let mut native = ws.watcher.lock().unwrap();
    let mut poll = ws.poll.lock().unwrap();
    for r in old.iter().filter(|r| !new.contains(r)) {
        let w: Option<&mut dyn Watcher> = if polled(r) && poll.is_some() { poll.as_mut().map(|w| w as _) } else { native.as_mut().map(|w| w as _) };
        if let Some(w) = w {
            let _ = w.unwatch(r);
        }
    }
    // a store whose watch failed is NOT recorded as watched: it stays missing from `old`, so the next
    // projects.json change retries it instead of never seeing its changes at all
    let mut watched: BTreeSet<PathBuf> = new.iter().filter(|r| old.contains(r)).cloned().collect();
    for r in new.iter().filter(|r| !old.contains(r)) {
        let w: Option<&mut dyn Watcher> = if polled(r) && poll.is_some() { poll.as_mut().map(|w| w as _) } else { native.as_mut().map(|w| w as _) };
        match w.map(|w| w.watch(r, RecursiveMode::Recursive)) {
            None | Some(Ok(())) => {
                watched.insert(r.clone());
            }
            Some(Err(e)) => eprintln!("blurt: can't watch {}: {e}", r.display()),
        }
    }
    drop((native, poll));
    let scope = app.asset_protocol_scope();
    for r in &new {
        // frames, clips, shots and card thumbnails
        let _ = scope.allow_directory(r, true);
    }
    let _ = scope.allow_directory(paths::handoff_dir(), true);
    *old = watched.into_iter().collect();
}

/// Re-index these items / session dirs, then tell the pages.
pub fn update(app: &AppHandle, targets: &[PathBuf]) {
    let runner = app.state::<AppState>().runner();
    if runner.has("index.py") && runner.uv.is_some() {
        let mut args = vec!["update".to_string()];
        args.extend(targets.iter().map(|d| scripts::s(d)));
        if let Err(e) = runner.run("index.py", &args, None, Duration::from_secs(60)) {
            eprintln!("blurt: index.py update: {e}");
        }
    }
    items::bump();
    let _ = app.emit("index://changed", json!({"paths": targets.iter().map(|d| scripts::s(d)).collect::<Vec<_>>()}));
    if targets.iter().any(|t| t.starts_with(paths::inbox_store())) {
        island::refresh_cards(app);
    }
    island::refresh(app);
}

/// Startup: migrate old sessions, build / refresh the index, tidy old jobs — in the background, silently.
pub fn initial_scan(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        let runner = app.state::<AppState>().runner();
        let _ = app.emit("index://status", json!({"scanning": true}));
        let ready = runner.has("index.py") && runner.uv.is_some();
        if ready && runner.has("items.py") {
            if let Err(e) = runner.run("items.py", &["migrate".into(), "--all".into()], None, Duration::from_secs(300)) {
                eprintln!("blurt: items.py migrate: {e}");
            }
        }
        if ready && runner.has("projects.py") {
            let _ = runner.run("projects.py", &["migrate".into()], None, Duration::from_secs(60));
        }
        let res = if ready {
            runner.run("index.py", &["scan".into()], None, Duration::from_secs(300)).map_err(String::from)
        } else {
            Err(if runner.uv.is_none() { "uv" } else { "scripts" }.to_string())
        };
        if runner.has("jobs.py") {
            let _ = runner.run("jobs.py", &["gc".into()], None, Duration::from_secs(60));
        }
        let _ = app.emit("index://status", json!({"scanning": false, "error": res.as_ref().err()}));
        refresh(&app);
        items::bump();
        let _ = app.emit("index://changed", json!({"paths": []}));
        island::refresh(&app);
        island::refresh_cards(&app);
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_paths_to_index_targets() {
        let stores = vec![PathBuf::from("/r/.blurt"), PathBuf::from("/h/Blurt/inbox")];
        let t = |p: &str| index_target(&stores, Path::new(p));
        assert_eq!(t("/r/.blurt/items/BA-12-登录.md"), Some(PathBuf::from("/r/.blurt/items/BA-12-登录.md")));
        assert_eq!(t("/r/.blurt/items/.BA-12.md.123.tmp"), None);
        assert_eq!(t("/r/.blurt/sessions/20261021/batch.json"), Some(PathBuf::from("/r/.blurt/sessions/20261021")));
        assert_eq!(t("/h/Blurt/inbox/sessions/x-shots/shots/001.png"), Some(PathBuf::from("/h/Blurt/inbox/sessions/x-shots")));
        assert_eq!(t("/r/.blurt/sessions/20261021/live/audio.pcm"), None);
        assert_eq!(t("/r/.blurt/assets/u1/1.png"), None);
        assert_eq!(t("/r/.blurt/store.json"), None);
        assert_eq!(t("/elsewhere/items/x.md"), None);
    }

    #[test]
    fn read_events_are_ignored_but_changes_react() {
        use notify::event::{AccessKind, AccessMode, CreateKind, DataChange, ModifyKind, RemoveKind};
        let kind = |k: notify::EventKind| notify::Event::new(k).add_path(PathBuf::from("/h/.blurt/projects.json")).kind;
        // what a plain read fires on Linux (issue #151's loop)
        assert!(!reacts(&kind(notify::EventKind::Access(AccessKind::Open(AccessMode::Any)))));
        assert!(!reacts(&kind(notify::EventKind::Access(AccessKind::Close(AccessMode::Read)))));
        assert!(!reacts(&kind(notify::EventKind::Access(AccessKind::Read))));
        // what a change fires
        assert!(reacts(&kind(notify::EventKind::Access(AccessKind::Close(AccessMode::Write)))));
        assert!(reacts(&kind(notify::EventKind::Modify(ModifyKind::Data(DataChange::Any)))));
        assert!(reacts(&kind(notify::EventKind::Create(CreateKind::File))));
        assert!(reacts(&kind(notify::EventKind::Remove(RemoveKind::File))));
    }

    #[test]
    fn pending_buckets_dedupe_and_keep_the_first_event_time() {
        let mut bucket: BTreeSet<PathBuf> = Default::default();
        let mut at = Instant::now();
        std::thread::sleep(Duration::from_millis(10));
        note_pending(&mut bucket, &mut at, PathBuf::from("/j/j-1.json"));
        let first = at;
        std::thread::sleep(Duration::from_millis(10));
        note_pending(&mut bucket, &mut at, PathBuf::from("/j/j-2.json"));
        note_pending(&mut bucket, &mut at, PathBuf::from("/j/j-2.json")); // duplicate path
        assert_eq!(bucket.len(), 2);
        assert_eq!(at, first); // a steady stream must not push the flush deadline away
    }

    #[test]
    fn routes_paths_to_their_action() {
        let stores = vec![PathBuf::from("/r/.blurt"), PathBuf::from("/h/Blurt/inbox")];
        let r = |p: &str| route(&stores, Path::new("/h/.blurt/projects.json"), Path::new("/h/.blurt/jobs"), Path::new(p));
        assert_eq!(r("/h/.blurt/projects.json"), Some(Action::Projects));
        assert_eq!(r("/h/.blurt/jobs/j-1.json"), Some(Action::Job(PathBuf::from("/h/.blurt/jobs/j-1.json"))));
        assert_eq!(r("/r/.blurt/items/BA-12.md"), Some(Action::Store(PathBuf::from("/r/.blurt/items/BA-12.md"))));
        assert_eq!(r("/h/Blurt/inbox/sessions/s1/batch.json"), Some(Action::Store(PathBuf::from("/h/Blurt/inbox/sessions/s1"))));
        assert_eq!(r("/r/.blurt/store.json"), None);
        assert_eq!(r("/elsewhere/items/x.md"), None);
    }

    #[test]
    fn a_read_folds_nothing_but_a_change_folds_its_route() {
        let stores = vec![PathBuf::from("/h/Blurt/inbox")];
        let project = Path::new("/h/.blurt/projects.json");
        let jobs = Path::new("/h/.blurt/jobs");
        let event = |k: notify::EventKind| notify::Event::new(k).add_path(PathBuf::from("/h/.blurt/projects.json"));
        // what a plain read fires (issue #151's loop): dropped at the gate, before the router ever sees it
        let read = notify::EventKind::Access(notify::event::AccessKind::Open(notify::event::AccessMode::Any));
        assert!(fold_decision(&event(read).kind, &stores, project, jobs, &[PathBuf::from("/h/.blurt/projects.json")], Path::is_dir).is_empty());
        // the same path as a real change routes
        let write = notify::EventKind::Modify(notify::event::ModifyKind::Data(notify::event::DataChange::Any));
        assert_eq!(fold_decision(&event(write).kind, &stores, project, jobs, &[PathBuf::from("/h/.blurt/projects.json")], Path::is_dir), vec![Action::Projects]);
        // a store folder that still exists is not "a store went missing"
        let created = notify::Event::new(notify::EventKind::Create(notify::event::CreateKind::Folder)).add_path(PathBuf::from("/h/Blurt/inbox"));
        let exists = |p: &Path| p == Path::new("/h/Blurt/inbox");
        assert!(fold_decision(&created.kind, &stores, project, jobs, &[PathBuf::from("/h/Blurt/inbox")], exists).is_empty());
    }

    #[test]
    fn the_drain_is_capped_so_flushes_survive_a_storm() {
        let (tx, rx) = std::sync::mpsc::sync_channel::<notify::Result<notify::Event>>(16);
        let ev = || Ok(notify::Event::new(notify::EventKind::Modify(notify::event::ModifyKind::Data(notify::event::DataChange::Any))));
        for _ in 0..20 {
            let _ = tx.try_send(ev()); // the bounded queue drops the last 2
        }
        let mut folded = 0;
        drain(&rx, EVENT_QUEUE, |_| folded += 1);
        assert_eq!(folded, 16);
    }
}
