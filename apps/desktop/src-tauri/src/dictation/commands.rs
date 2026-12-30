//! What Settings → Dictation and Settings → Cloud call (the Mac's Settings/DictationModels.swift, CloudServices
//! pane): dictation's speech models (`transcribe.py dictation-models`), one download at a time with its progress
//! (`transcribe.py setup --model-id`; stderr's "N/M MB" lines become `model-download` events), the model in use, and
//! the cloud services (cloud.rs) with a Test that makes one tiny request (`polish.py serve`'s `cloud_check`), and a
//! Custom Model's Save that runs the job itself first (`polish_cloud.py check`).

use std::io::{BufRead, BufReader};
use std::process::Stdio;
use std::sync::Mutex;
use std::time::Duration;

use serde_json::{json, Value};
use tauri::{AppHandle, Emitter, Manager};

use super::{cloud, saved, server};
use crate::{scripts, settings, AppState};

type R<T> = Result<T, String>;

static DOWNLOADING: Mutex<Option<String>> = Mutex::new(None);
/// The download's progress (MB done, MB in all): the island's "still downloading (412 MB / 950 MB)".
pub static PROGRESS: Mutex<Option<(f64, f64)>> = Mutex::new(None);
/// …and once it is all here, how much of it is unpacked (per cent)
pub static INSTALLING: Mutex<Option<u32>> = Mutex::new(None);
/// dictation's model is on this PC (None: not known yet) — the key says so at once instead of listening for nothing
pub static READY: Mutex<Option<bool>> = Mutex::new(None);

/// `dictation-models`' last answer: what Download… gets, whether a weaker model ran, whether the pick is a cloud one.
pub static MODELS: Mutex<Option<Value>> = Mutex::new(None);

/// Room left for everything else once a model is in (the founder, 2026-11-21: what is left + 2 GB; the Mac's
/// ModelDownloadNotice.headroomMB).
const HEADROOM_MB: f64 = 2048.0;

/// Free space on the volume that holds `dir` (MB; the nearest folder that exists). None: it couldn't be read — never a
/// refusal on a guess.
pub fn free_mb(dir: &std::path::Path) -> Option<f64> {
    let mut d = dir.to_path_buf();
    while !d.exists() {
        if !d.pop() {
            return None;
        }
    }
    free_mb_at(&d)
}

#[cfg(windows)]
fn free_mb_at(d: &std::path::Path) -> Option<f64> {
    use windows::core::HSTRING;
    use windows::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;
    let mut avail = 0u64;
    unsafe { GetDiskFreeSpaceExW(&HSTRING::from(d.as_os_str()), Some(&mut avail), None, None) }.ok()?;
    Some(avail as f64 / 1_048_576.0)
}

#[cfg(target_os = "linux")]
fn free_mb_at(d: &std::path::Path) -> Option<f64> {
    use std::os::unix::ffi::OsStrExt;
    let c = std::ffi::CString::new(d.as_os_str().as_bytes()).ok()?;
    let mut st: libc::statvfs = unsafe { std::mem::zeroed() };
    if unsafe { libc::statvfs(c.as_ptr(), &mut st) } != 0 {
        return None;
    }
    Some(st.f_bavail as f64 * st.f_frsize as f64 / 1_048_576.0)
}

#[cfg(not(any(windows, target_os = "linux")))]
fn free_mb_at(_d: &std::path::Path) -> Option<f64> {
    None
}

/// "disk_full:<need MB>:<free MB>" when a download of `size_mb` (plus the headroom) doesn't fit in `free`: the pages
/// turn it into "4.5 GB needed, 3.1 GB free · Show Storage" (ModelDownload.tsx diskShort). None: it fits.
pub fn disk_short(size_mb: f64, free: Option<f64>) -> Option<String> {
    let free = free?;
    let need = size_mb.max(0.0) + HEADROOM_MB;
    (size_mb >= 1.0 && need > free).then(|| format!("disk_full:{}:{}", need.round(), free.max(0.0).round()))
}

fn remember_models(v: &Value) {
    *READY.lock().unwrap() = Some(v["ready"] == json!(true));
    *MODELS.lock().unwrap() = Some(v.clone());
}

/// Ask `dictation-models` (a `uv run`, ~1 s) and remember whether a dictation can run. The cloud speech keys go with
/// it (a cloud model is ready only with its key: cloud.rs `speech_env`).
pub fn refresh_ready(runner: &crate::scripts::Runner) {
    if let Ok(v) = runner.run_env(
        "transcribe.py",
        &["dictation-models".into()],
        None,
        Duration::from_secs(120),
        &cloud::speech_env(),
    ) {
        remember_models(&v);
    }
}

/// Set one `record.dictation` key, keeping the others (the merge is two levels deep: the whole object goes back).
pub fn set_dictation(key: &str, value: Value) -> R<()> {
    let mut d = settings::read_config()
        .pointer("/record/dictation")
        .cloned()
        .filter(Value::is_object)
        .unwrap_or(json!({}));
    if value.is_null() {
        d.as_object_mut().map(|o| o.remove(key));
    } else {
        d[key] = value;
    }
    settings::merge(json!({"record": {"dictation": d}})).map(|_| ())
}

pub fn downloading() -> bool {
    DOWNLOADING.lock().unwrap().is_some()
}

/// The model coming down now (the agent-setup endpoint's `status`).
pub fn downloading_id() -> Option<String> {
    DOWNLOADING.lock().unwrap().clone()
}

/// The download's process while it runs (Stop kills it and everything it started).
static DL_PROC: Mutex<Option<std::process::Child>> = Mutex::new(None);

/// Stop the download (the tray's and Settings' Stop; the Mac's ModelDownloads.stop): its process tree ends and what
/// it left half-written goes (`*.part`, Hugging Face's `*.incomplete`, a model's `.<dir>.tar.bz2`), so nothing
/// half-there passes for a model. → whether one was running.
#[tauri::command]
pub fn model_download_cancel() -> bool {
    let Some(mut c) = DL_PROC.lock().unwrap().take() else { return false };
    scripts::kill_tree(&mut c);
    clean_partial(&crate::paths::blurt_home().join("models"));
    true
}

fn clean_partial(dir: &std::path::Path) {
    for e in std::fs::read_dir(dir).into_iter().flatten().filter_map(Result::ok) {
        let p = e.path();
        let name = e.file_name().to_string_lossy().into_owned();
        if p.is_dir() {
            clean_partial(&p);
        } else if name.ends_with(".part") || name.ends_with(".incomplete") || (name.starts_with('.') && name.ends_with(".tar.bz2")) {
            let _ = std::fs::remove_file(&p);
        }
    }
}

#[tauri::command(async)]
pub fn dictation_models(state: tauri::State<'_, AppState>) -> R<Value> {
    let mut v = state
        .runner()
        .run_env(
            "transcribe.py",
            &["dictation-models".into()],
            None,
            Duration::from_secs(90),
            &cloud::speech_env(),
        )
        .map_err(String::from)?;
    remember_models(&v);
    v["downloading"] = json!(DOWNLOADING.lock().unwrap().clone());
    v["dashscope_model"] = json!(cloud::dashscope_speech_model());
    // said beside the size before Download (the founder, 2026-11-21)
    v["free_mb"] = json!(free_mb(&crate::paths::blurt_home().join("models")));
    Ok(v)
}

/// Which Model Studio speech model its recogniser (qwen3-asr-flash) uses — None: Qwen3-ASR Flash — and dictation on
/// it; the Mac's CloudSpeech.saveDashScope. The speech server holds the model it started with: it restarts.
#[tauri::command]
pub fn dictation_dashscope_model(model: Option<String>) -> R<()> {
    let m = model.map(|m| m.trim().to_string()).filter(|m| !m.is_empty() && m != "qwen3-asr-flash");
    settings::update(|cfg| {
        if cfg.get("asr").and_then(Value::as_object).is_none() {
            cfg["asr"] = json!({});
        }
        if cfg["asr"].get("cloud").and_then(Value::as_object).is_none() {
            cfg["asr"]["cloud"] = json!({});
        }
        let all = cfg["asr"]["cloud"].as_object_mut().expect("an object");
        match &m {
            Some(m) => {
                all.insert("qwen3-asr-flash".into(), json!({"model": m}));
            }
            None => {
                all.remove("qwen3-asr-flash");
            }
        }
    })?;
    dictation_use(Some("qwen3-asr-flash".into()))
}

/// "  unpacking 40%" (transcribe.py `_install_archive`)
fn unpacked(line: &str) -> Option<u32> {
    line.trim().strip_prefix("unpacking ")?.strip_suffix('%')?.parse().ok()
}

/// Start downloading a speech model; progress arrives as `model-download` events {id, done_mb, total_mb, state},
/// with `installing` (per cent) once it is all here.
#[tauri::command]
pub fn model_download(app: AppHandle, id: String) -> R<()> {
    // the size Download… promised (the catalogue's size_mb): the bar counts up to it even when the archive itself is
    // smaller, so "x / y" never names a second size (the Mac's max(p.total, sizeMB))
    let promised = MODELS
        .lock()
        .unwrap()
        .as_ref()
        .and_then(|v| v["models"].as_array().cloned())
        .and_then(|ms| ms.iter().find(|m| m["id"] == json!(id)).and_then(|m| m["size_mb"].as_f64()))
        .unwrap_or(0.0);
    // it has to fit, with 2 GB to spare, before anything starts (every surface: the Welcome, Settings, the island)
    if let Some(short) = disk_short(promised, free_mb(&crate::paths::blurt_home().join("models"))) {
        return Err(short);
    }
    {
        let mut d = DOWNLOADING.lock().unwrap();
        if d.is_some() {
            return Err("a download is already running".into());
        }
        *d = Some(id.clone());
    }
    let runner = app.state::<AppState>().runner();
    let argv = match runner.argv(
        "transcribe.py",
        &[
            "setup".into(),
            "--model-id".into(),
            id.clone(),
            "--parent".into(),
            std::process::id().to_string(),
        ],
    ) {
        Ok(a) => a,
        Err(e) => {
            *DOWNLOADING.lock().unwrap() = None;
            return Err(e.message);
        }
    };
    std::thread::spawn(move || {
        // its own process group (Unix) / a tree taskkill ends (Windows): Stop ends uv and the Python under it
        let mut c = scripts::daemon_command(&argv);
        c.stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());
        let emit = |state: &str, done: f64, total: f64, msg: Option<String>| {
            let total = if total > 0.0 { total.max(promised) } else { total };
            *PROGRESS.lock().unwrap() = (state == "running" && total > 0.0).then_some((done, total));
            *INSTALLING.lock().unwrap() = None;
            let _ = app.emit("model-download", json!({"id": id, "state": state, "done_mb": done, "total_mb": total, "message": msg}));
        };
        // all of it is here and being unpacked: over a minute for the large ones
        let installing = |pct: u32| {
            *INSTALLING.lock().unwrap() = Some(pct);
            let _ = app.emit("model-download", json!({"id": id, "state": "running", "done_mb": promised, "total_mb": promised, "installing": pct}));
        };
        // the download's last words on stderr (what failed: no uv, offline …): the log and the failed event say them
        let mut last_err = String::new();
        emit("running", 0.0, 0.0, None);
        let ok = match c.spawn() {
            Ok(mut ch) => {
                let err_pipe = ch.stderr.take();
                let out_pipe = ch.stdout.take();
                *DL_PROC.lock().unwrap() = Some(ch);
                if let Some(err) = err_pipe {
                    for line in BufReader::new(err).lines().map_while(Result::ok) {
                        if let Some(pct) = unpacked(&line) {
                            installing(pct);
                            continue;
                        }
                        if !line.trim().is_empty() && !line.trim().ends_with("MB") {
                            last_err = line.trim().chars().take(300).collect();
                        }
                        // "  412/950 MB" (transcribe.progress_line)
                        if let Some((a, b)) = line
                            .trim()
                            .strip_suffix("MB")
                            .and_then(|x| x.trim().split_once('/'))
                        {
                            if let (Ok(d), Ok(t)) =
                                (a.trim().parse::<f64>(), b.trim().parse::<f64>())
                            {
                                emit("running", d, t, None);
                            }
                        }
                    }
                }
                let mut out = String::new();
                if let Some(mut o) = out_pipe {
                    use std::io::Read;
                    let _ = o.read_to_string(&mut out);
                }
                // Stop took the process (and waited for it): a stopped download isn't a failed one
                let Some(mut ch) = DL_PROC.lock().unwrap().take() else {
                    *DOWNLOADING.lock().unwrap() = None;
                    emit("stopped", 0.0, 0.0, None);
                    return;
                };
                let st = ch.wait().map(|s| s.success()).unwrap_or(false);
                st && out
                    .lines()
                    .last()
                    .and_then(|l| serde_json::from_str::<Value>(l).ok())
                    .is_some_and(|v| v["ok"] == json!(true))
            }
            Err(e) => {
                last_err = e.to_string();
                false
            }
        };
        *DOWNLOADING.lock().unwrap() = None;
        // the disk filled up on the way (the script's `disk_full`, ENOSPC): said as the refusal before a start is
        if !ok && (last_err.contains("No space left on device") || last_err.contains("[Errno 28]") || last_err.contains("disk_full")) {
            let free = free_mb(&crate::paths::blurt_home().join("models")).unwrap_or(0.0);
            last_err = format!("disk_full:{}:{}", (promised + HEADROOM_MB).round(), free.round());
        }
        if !ok {
            eprintln!("blurt: speech model download failed: {last_err}");
            // the island says so, with Retry (a take's "Download…" must not just go quiet)
            #[cfg(dict)]
            super::engine::model_failed();
        }
        emit(if ok { "done" } else { "failed" }, 0.0, 0.0, (!ok && !last_err.is_empty()).then(|| last_err.clone()));
        if ok {
            refresh_ready(&app.state::<AppState>().runner());
            // a take that failed for want of it gets Retry on the island
            #[cfg(dict)]
            super::engine::model_arrived();
            // the warm server holds the old pick: the next key-down starts one with this model
            let _ = server::call(
                server::ASR,
                &json!({"cmd": "exit"}),
                Duration::from_secs(2),
                None,
            );
            // spoken notes that waited for a model get their words (from the new server)
            #[cfg(dict)]
            crate::capture::hear_left(&app);
        }
    });
    Ok(())
}

/// Use this model for dictation (None: Automatic).
#[tauri::command]
pub fn dictation_use(id: Option<String>) -> R<()> {
    // the merge is two levels deep: record.dictation as a whole, or its other settings (key, mode, …) would go
    let mut d = settings::read_config()
        .pointer("/record/dictation")
        .cloned()
        .filter(Value::is_object)
        .unwrap_or(json!({}));
    match id {
        Some(i) => d["asr_model"] = json!(i),
        None => {
            d.as_object_mut().map(|o| o.remove("asr_model"));
        }
    }
    let now = d["asr_model"].as_str().map(str::to_string);
    settings::update(|cfg| {
        *cfg = settings::merged(std::mem::take(cfg), &json!({"record": {"dictation": d}}));
        follow_dictation(cfg, now.as_deref());
    })?;
    let _ = server::call(
        server::ASR,
        &json!({"cmd": "exit"}),
        Duration::from_secs(2),
        None,
    );
    Ok(())
}

/// The one choice Settings shows is dictation's: voice notes put on a cloud model with it (`cloud_ask_use`) leave that
/// model when dictation does, and the address kept for an OpenAI-compatible service goes with its last job.
fn follow_dictation(cfg: &mut Value, now: Option<&str>) {
    const CLOUD: [&str; 3] = ["qwen3-asr-flash", "volcengine-seedasr", "openai-compatible"];
    if let Some(m) = cfg.pointer_mut("/asr/models").and_then(Value::as_object_mut) {
        m.retain(|_, v| v.as_str().is_none_or(|v| !CLOUD.contains(&v) || Some(v) == now));
    }
    if now != Some("openai-compatible") {
        cloud::keep_speech_service(cfg, None);
    }
}

/// The yes to the window's one question (CloudSpeechAsk.tsx): the jobs nothing here can do (`cloud_ask_jobs`) go on this
/// cloud model — dictation, and the voice notes and recordings.
#[tauri::command]
pub fn cloud_ask_use(id: String, jobs: Vec<String>) -> R<()> {
    if jobs.iter().any(|j| j == "dictation") {
        dictation_use(Some(id.clone()))?;
    }
    settings::update(|cfg| {
        let mut models = cfg.pointer("/asr/models").cloned().filter(Value::is_object).unwrap_or(json!({}));
        for j in jobs.iter().filter(|j| ["note", "batch", "live"].contains(&j.as_str())) {
            models[j.as_str()] = json!(id);
        }
        *cfg = settings::merged(std::mem::take(cfg), &json!({"asr": {"models": models}}));
    })?;
    restart_asr();
    Ok(())
}

/// The speech server holds the cloud speech keys it started with: the next key-down starts one with the new ones.
fn restart_asr() {
    let _ = server::call(server::ASR, &json!({"cmd": "exit"}), Duration::from_secs(2), None);
}

#[tauri::command]
pub fn cloud_summary() -> Value {
    cloud::summary()
}

/// `region`: "china" or "global", for a service with two addresses (Model Studio): a key works only at its own region's,
/// so it is tried there and the service saved with it.
#[tauri::command(async)]
pub fn cloud_connect(
    app: AppHandle,
    preset: String,
    key: String,
    region: Option<String>,
    base_url: Option<String>,
) -> R<Value> {
    let svc = cloud::added(&preset, region.as_deref(), base_url.as_deref());
    // test before saving: a wrong key never becomes the one polish uses
    let test = cloud_check_service(&app, &svc, &key)?;
    if test["ok"] != json!(true) {
        return Ok(test);
    }
    cloud::connect_service(svc, Some(&key))?;
    restart_asr();
    Ok(json!({"ok": true, "ms": test["ms"], "summary": cloud::summary()}))
}

/// A connected service's sheet, Edit… (the Mac's CloudServiceSheet(editing:)): its region, address or name, and a new
/// key. `test`: only tries what the sheet says, with the saved key when none is typed, and saves nothing. Saving goes to
/// the same service, so the jobs on it stay (cloud.rs `save_edit`: a new key only when it works). Volcengine Speech:
/// `app_id`, and its Access Token as the key. The key is never in the answer.
/// {"ok", "ms"?, "summary"?} or {"ok": false, "code"}: the codes of `cloud_custom_connect` and `cloud_connect_speech`
#[tauri::command(async)]
#[allow(clippy::too_many_arguments)]
pub fn cloud_edit(
    app: AppHandle,
    id: String,
    region: Option<String>,
    base_url: Option<String>,
    name: Option<String>,
    app_id: Option<String>,
    key: String,
    test: bool,
) -> R<Value> {
    use crate::housekeeping as pair;
    let setup = cloud::setup();
    let old = setup["services"].as_array().into_iter().flatten().find(|s| s["id"] == json!(id)).cloned().ok_or("no such service")?;
    let new = cloud::edited(&old, region.as_deref(), base_url.as_deref(), name.as_deref());
    let saved = cloud::key(&id).filter(|_| cloud::key_fits(&old, &new));
    // a local server at another address needs no key either
    let typed = if saved.is_none() && old["preset"] != json!(pair::VOLC_SPEECH) { cloud::typed_key(&key, &cloud::address(&new).0) } else { key.trim().to_string() };
    let typed = typed.as_str();
    let refused = |code: &str| Ok(json!({"ok": false, "code": code}));
    // the key to try, and whether it is a new one
    let secret = if old["preset"] == json!(pair::VOLC_SPEECH) {
        match pair::speech_pair(app_id.as_deref().unwrap_or(""), typed, saved.as_deref()) {
            Ok(p) => p,
            Err(code) => return refused(code),
        }
    } else {
        if !cloud::valid_address(&cloud::address(&new).0) {
            return refused("address");
        }
        if let Some(code) = cloud::key_problem(typed, saved.is_some()) {
            return refused(code);
        }
        if typed.is_empty() { saved.clone().unwrap_or_default() } else { typed.to_string() }
    };
    let check = || {
        if old["preset"] == json!(pair::VOLC_SPEECH) {
            return Ok(Some(pair::check_speech_pair(&app.state::<AppState>().runner(), &secret)));
        }
        match cloud::check_model(&setup, &new) {
            Some(m) => ask(&app, &cloud::request(&new, &m, &secret)).map(Some),
            None => Ok(None),
        }
    };
    if test {
        return Ok(check()?.map_or_else(|| json!({"ok": false, "code": "no_model"}), |v| cloud::answer(&v)));
    }
    let fresh = (saved.as_deref() != Some(secret.as_str())).then_some(secret.as_str());
    let mut out = cloud::save_edit(&old, new.clone(), fresh, check, |svc, k| {
        cloud::connect_service(svc, k)?;
        restart_asr();
        Ok(())
    })?;
    if out["ok"] == json!(true) {
        out["summary"] = cloud::summary();
    }
    Ok(out)
}

/// The sheet's second line after Test for a service that also recognises speech (the Mac's checkSpeech): a short clip on
/// Model Studio's or OpenAI's recogniser, with what the sheet says. {"ok", "ms"} or {"ok": false, "code"}
#[tauri::command(async)]
pub fn cloud_edit_speech(app: AppHandle, id: String, region: Option<String>, base_url: Option<String>, key: String) -> R<Value> {
    let setup = cloud::setup();
    let old = setup["services"].as_array().into_iter().flatten().find(|s| s["id"] == json!(id)).cloned().ok_or("no such service")?;
    let svc = cloud::edited(&old, region.as_deref(), base_url.as_deref(), None);
    let (model_id, model) = match svc["preset"].as_str() {
        Some("dashscope") => ("qwen3-asr-flash", cloud::dashscope_speech_model()),
        Some("openai") => ("openai-compatible", None),
        _ => return Err("not a speech service".into()),
    };
    let typed = key.trim();
    let Some(k) = (if typed.is_empty() { cloud::key(&id).filter(|_| cloud::key_fits(&old, &svc)) } else { Some(typed.to_string()) }) else {
        return Ok(json!({"ok": false, "code": "no_key"}));
    };
    let body = json!({"key": k, "base_url": cloud::address(&svc).0, "model": model});
    Ok(cloud::answer(&check_speech(&app.state::<AppState>().runner(), model_id, &body)))
}

/// `transcribe.py check-cloud`: one small clip to a cloud recogniser; the key on stdin, never on the command line or in a log.
pub(crate) fn check_speech(runner: &scripts::Runner, model_id: &str, body: &Value) -> Value {
    let args: Vec<String> = ["check-cloud", "--model-id", model_id].iter().map(|s| s.to_string()).collect();
    match runner.run("transcribe.py", &args, Some(body.to_string().as_bytes()), Duration::from_secs(45)) {
        Ok(v) => v,
        Err(e) => serde_json::from_str::<Value>(e.stdout.lines().last().unwrap_or("")).unwrap_or_else(|_| json!({"ok": false, "code": "error"})),
    }
}

#[tauri::command]
pub fn cloud_disconnect(id: String) -> R<Value> {
    cloud::disconnect(&id)?;
    restart_asr();
    Ok(cloud::summary())
}

/// Advanced → Custom Model… in a text job's pop-up (the Mac's CustomModelModel.save): any service's model for one job,
/// by its id — on a connected service (`service`: its id, its saved key unless a new one is typed) or a new one
/// (`preset`, `region` for a preset with two addresses, `base_url` for the user's own address, `name`). What can be
/// checked here goes first (the address, the model id, the key), then the job itself (`polish_cloud.py check` with the
/// job: one short sentence, or a small picture with text for Copy Text from Screen); only when that passes is the
/// service saved and the job put on the model. `jobs` (Add Cloud Model's 用于 boxes, for a service Blurt never
/// measured): each is checked in turn and nothing is saved unless all pass; then each is put on the model.
/// {"ok", "ms", "service", "summary"} or {"ok": false, "code", "job"?}: address | model_id | no_key | key_spaces |
/// key_characters | auth | network | timeout | rate_limited | model | vision | empty | … (`job`: the one that failed)
#[tauri::command(async)]
#[allow(clippy::too_many_arguments)]
pub fn cloud_custom_connect(
    app: AppHandle,
    job: Option<String>,
    jobs: Option<Vec<String>>,
    service: Option<String>,
    preset: Option<String>,
    region: Option<String>,
    base_url: Option<String>,
    name: Option<String>,
    key: String,
    model: String,
) -> R<Value> {
    let jobs = cloud::job_list(job.as_deref(), jobs.as_deref())?;
    let services: Vec<Value> = cloud::setup()["services"].as_array().cloned().unwrap_or_default();
    let existing = match service.as_deref().filter(|s| !s.is_empty()) {
        Some(id) => Some(services.iter().find(|x| x["id"] == json!(id)).cloned().ok_or("no such service")?),
        None => None,
    };
    let svc = match &existing {
        Some(s) => s.clone(),
        None => {
            let pid = preset.as_deref().ok_or("give a preset")?;
            let p = cloud::preset(pid).ok_or_else(|| format!("unknown preset {pid}"))?;
            let taken: Vec<String> = services.iter().filter_map(|x| x["id"].as_str().map(String::from)).collect();
            let mut s = json!({"id": cloud::new_id(pid, &taken), "preset": pid});
            let r = region.as_deref().filter(|r| ["china", "global"].contains(r));
            if p.regional() {
                s["region"] = json!(r.unwrap_or("global"));
            }
            // the preset's own address is kept as none (it follows the region)
            let b = base_url.as_deref().map(str::trim).unwrap_or("");
            if !b.is_empty() && Some(b) != p.base(s["region"].as_str()) {
                s["base_url"] = json!(b);
            }
            if let Some(n) = name.as_deref().map(str::trim).filter(|n| p.custom() && !n.is_empty()) {
                s["name"] = json!(n);
            }
            s
        }
    };
    let id = svc["id"].as_str().unwrap_or("").to_string();
    let typed = if existing.is_some() { key.trim().to_string() } else { cloud::typed_key(&key, &cloud::address(&svc).0) };
    let saved = existing.as_ref().and_then(|_| cloud::key(&id));
    let m = model.trim().to_string();
    if let Some(code) = cloud::custom_problem(&cloud::address(&svc).0, &m, &typed, saved.is_some()) {
        return Ok(json!({"ok": false, "code": code}));
    }
    let k = if typed.is_empty() { saved.unwrap_or_default() } else { typed.clone() };
    let runner = app.state::<AppState>().runner();
    let mut ms = Value::Null;
    for job in &jobs {
        // the key on stdin, never on the command line
        let body = json!({"cloud": cloud::request(&svc, &m, &k), "job": job}).to_string();
        let v = match runner.run("polish_cloud.py", &["check".to_string()], Some(body.as_bytes()), Duration::from_secs(45)) {
            Ok(v) => v,
            Err(e) => e
                .stdout
                .lines()
                .rev()
                .find_map(|l| serde_json::from_str::<Value>(l.trim()).ok())
                .unwrap_or_else(|| json!({"ok": false, "code": "error"})),
        };
        if v["ok"] != json!(true) {
            let code = v["code"].as_str().filter(|c| !c.is_empty()).unwrap_or("error");
            return Ok(json!({"ok": false, "code": code, "job": job}));
        }
        ms = v["ms"].clone();
    }
    if existing.is_none() || !typed.is_empty() {
        cloud::connect_service(svc, Some(&typed))?;
        // a key that also recognises speech (OpenAI, Model Studio): the next take's speech server has it
        restart_asr();
    }
    for job in &jobs {
        cloud::set_job(job, &id, &m)?;
    }
    Ok(json!({"ok": true, "ms": ms, "service": id, "summary": cloud::summary()}))
}

/// One tiny request to a service, at its own address (its region's).
pub(crate) fn cloud_check_service(app: &AppHandle, svc: &Value, key: &str) -> R<Value> {
    let model = cloud::check_model(&cloud::setup(), svc).ok_or("pick a model for this service")?;
    ask(app, &cloud::request(svc, &model, key))
}

fn ask(app: &AppHandle, c: &Value) -> R<Value> {
    let runner = app.state::<AppState>().runner();
    server::ensure(&runner, server::POLISH, "polish.py", &[])?;
    if !server::wait_ready(server::POLISH, Duration::from_secs(30)) {
        return Err("polish server didn't start".into());
    }
    server::call(
        server::POLISH,
        &json!({"cmd": "cloud_check", "cloud": c}),
        Duration::from_secs(20),
        None,
    )
    .ok_or_else(|| "no answer".into())
}

/// The dictation key seen by Blurt's own window (App.tsx, dictkey.ts): "AltRight" / "AltLeft" / "ControlRight" (engine.rs
/// `forward_key`).
#[tauri::command]
pub fn dictation_key_forward(code: String, down: bool) {
    #[cfg(dict)]
    {
        // GNOME's shortcut is the key, and it reaches Blurt's own windows too: right Alt is none of ours then
        #[cfg(target_os = "linux")]
        if super::keys_linux::mode() == "portal" {
            return;
        }
        let vk = match code.as_str() {
            "AltRight" => 0xA5,
            "AltLeft" => 0xA4,
            "ControlRight" => 0xA3,
            "Joined" => super::engine::JOINED,
            _ => return,
        };
        super::engine::forward_key(vk, down);
    }
    #[cfg(not(dict))]
    let _ = (code, down);
}

/// Dictation's key and cancel key where they are a combination, and what is wrong with them (hotkeys.rs).
#[tauri::command]
pub fn dictation_key_rows(app: AppHandle) -> Value {
    crate::hotkeys::dictation_rows(&app)
}

// ------------------------------------------------------------------ saved info (saved.rs)

#[tauri::command]
pub fn dictation_saved() -> Value {
    json!(saved::load().iter().map(saved::Info::json).collect::<Vec<_>>())
}

/// Add an item or change the one with its id; `at`: where it was (Undo). {"ok", "items"} or {"ok": false, "code"}:
/// name_taken | empty | unreadable.
#[tauri::command(async)]
pub fn dictation_saved_put(id: String, name: String, text: String, at: Option<usize>) -> Value {
    saved_answer(saved::put(&saved::path(), saved::Info { id, name, text }, at).map(|_| None))
}

/// → as above, with `at`: where it was.
#[tauri::command(async)]
pub fn dictation_saved_remove(id: String) -> Value {
    saved_answer(saved::remove(&saved::path(), &id))
}

fn saved_answer(r: Result<Option<usize>, saved::Refusal>) -> Value {
    match r {
        Ok(at) => json!({"ok": true, "at": at, "items": dictation_saved()}),
        Err(why) => json!({"ok": false, "code": why.code()}),
    }
}

// ------------------------------------------------------------------ the apps dictated into (Style by app)

/// The apps dictated into, most used first (as often: the one used last first; the Mac's `DictationStyleApps.ranked`), then
/// `more` (the ones with a style of their own, the ones just added): {"app": its executable's stem, "name", "exe_path",
/// "takes", "category", "terminal"}. Blurt itself isn't one.
#[tauri::command(async)]
pub fn dictation_apps(more: Vec<String>) -> Value {
    let own = std::env::current_exe().ok().map(|p| super::apps::stem(&p.to_string_lossy()));
    let mut used = super::history::apps_used();
    for m in more {
        let app = super::apps::stem(&m);
        if !app.is_empty() && !used.iter().any(|u| u["app"] == json!(app)) {
            used.push(json!({"app": app, "name": null, "exe_path": m.contains(['\\', '/']).then_some(m), "takes": 0}));
        }
    }
    used.retain(|u| u["app"].as_str().is_some_and(|a| Some(a) != own.as_deref()));
    for u in &mut used {
        let app = u["app"].as_str().unwrap_or("").to_string();
        u["category"] = json!(super::apps::category(Some(&app)).as_str());
        u["terminal"] = json!(super::apps::is_terminal(Some(&app)));
    }
    json!(used)
}

/// Add App…: a program picked in a file dialog (Windows: .exe files, from Program Files; Linux: /usr/bin). None: cancelled.
#[tauri::command(async)]
pub fn dictation_app_pick(app: AppHandle) -> Option<String> {
    use tauri_plugin_dialog::DialogExt;
    let mut d = app.dialog().file();
    #[cfg(windows)]
    {
        d = d.add_filter("exe", &["exe"]);
        if let Some(p) = std::env::var_os("ProgramFiles") {
            d = d.set_directory(p);
        }
    }
    #[cfg(not(windows))]
    {
        d = d.set_directory("/usr/bin");
    }
    let picked = d.blocking_pick_file()?.into_path().ok()?;
    Some(picked.to_string_lossy().into_owned())
}

// ------------------------------------------------------------------ the word list, the microphone

fn vocab_path() -> std::path::PathBuf {
    crate::paths::blurt_home().join("dictation").join("vocabulary.json")
}

fn vocab_doc() -> Value {
    let mut d = std::fs::read_to_string(vocab_path())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .filter(Value::is_object)
        .unwrap_or(json!({}));
    super::words::migrate(&mut d);
    d
}

/// The word list (Settings → Dictation → Words): every term but the removed ones, suggestions marked by `state`.
#[tauri::command]
pub fn dictation_words() -> Value {
    json!({"terms": super::words::listed(&vocab_doc())})
}

/// Edit the word list: `op` add (`term` may be "a, b, c") | remove | remove_list (a word a line) | rename (`to`) | accept | reject | restore |
/// suggest.
#[tauri::command]
pub fn dictation_words_edit(op: String, term: String, to: Option<String>) -> R<Value> {
    use super::words;
    let mut d = vocab_doc();
    let changed = match op.as_str() {
        "add" => words::add(&mut d, &term, &chrono::Local::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, false)) > 0,
        "remove" => words::remove(&mut d, &term),
        // an import's Undo: a word a line
        "remove_list" => term.lines().fold(false, |c, t| words::remove(&mut d, t) || c),
        "rename" => words::rename(&mut d, &term, to.as_deref().unwrap_or("")),
        "accept" | "restore" => words::set_state(&mut d, &term, "active"),
        "reject" => words::set_state(&mut d, &term, "rejected"),
        // Undo of Add / Ignore on a word waiting for review: it waits again
        "suggest" => words::set_state(&mut d, &term, "suggested"),
        _ => return Err(format!("unknown op {op}")),
    };
    if changed {
        save_vocab(&d)?;
    }
    Ok(json!({"changed": changed, "terms": words::listed(&d)}))
}

/// Words → Import from File…: the Open dialog, then the file's words (a word a line, or a CSV from a spreadsheet or
/// another dictation app: dictation_vocab.py `read-list`) into the list. None: cancelled. {"read": how many words the
/// file has (null: it can't be read), "added": the new ones (Undo takes them out: op "remove_list")}.
#[tauri::command(async)]
pub fn dictation_words_import(app: AppHandle) -> R<Option<Value>> {
    use tauri_plugin_dialog::DialogExt;
    let Some(f) = app.dialog().file().add_filter("CSV, TXT", &["csv", "tsv", "txt"]).blocking_pick_file() else { return Ok(None) };
    let path = f.into_path().map_err(|e| e.to_string())?;
    let args = ["read-list".to_string(), path.to_string_lossy().into_owned()];
    let read = app.state::<AppState>().runner().run("dictation_vocab.py", &args, None, Duration::from_secs(30)).unwrap_or(Value::Null);
    if read["ok"] != json!(true) {
        return Ok(Some(json!({"read": null, "added": []})));
    }
    let words = read["words"].as_array().cloned().unwrap_or_default();
    let mut d = vocab_doc();
    let added = super::words::add_list(&mut d, &words, &chrono::Local::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, false));
    if !words.is_empty() {
        save_vocab(&d)?;
    }
    Ok(Some(json!({"read": words.len(), "added": added})))
}

/// Words → Export…: the user's own words as a CSV, a word a line.
#[tauri::command(async)]
pub fn dictation_words_export(app: AppHandle, name: String) -> R<()> {
    use tauri_plugin_dialog::DialogExt;
    let Some(f) = app.dialog().file().set_file_name(format!("{name}.csv")).add_filter("CSV", &["csv"]).blocking_save_file() else { return Ok(()) };
    std::fs::write(f.into_path().map_err(|e| e.to_string())?, super::words::csv(&vocab_doc())).map_err(|e| e.to_string())
}

fn save_vocab(d: &Value) -> R<()> {
    let p = vocab_path();
    if let Some(dir) = p.parent() {
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    let tmp = p.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_string_pretty(d).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, &p).map_err(|e| e.to_string())
}

/// What a voice edit put right (`words::learn`): (what stood there, the name).
#[cfg_attr(not(dict), allow(dead_code))]
pub(super) fn learn_words(fixes: &[(String, String)]) -> Vec<(String, super::words::Learned)> {
    let mut d = vocab_doc();
    let now = chrono::Local::now().to_rfc3339_opts(chrono::SecondsFormat::Secs, false);
    let out: Vec<_> = fixes.iter().filter_map(|(h, f)| Some((f.clone(), super::words::learn(&mut d, h, f, &now)?))).collect();
    if !out.is_empty() {
        if let Err(e) = save_vocab(&d) {
            eprintln!("dictation: words: {e}");
            return vec![];
        }
    }
    out
}

/// An app's icon as Windows shows it (the Dictation page's rows; the Mac shows the app's icon there), a PNG data URL, or
/// null (a letter tile then). `exe`: the executable's path as the history keeps it (`exe_path`), or only its file name
/// for an older entry — then a running process of that name lends its path. Cached per executable.
#[tauri::command(async)]
pub fn app_icon(exe: String) -> Option<String> {
    #[cfg(windows)]
    {
        super::insert_win::icon_png(&exe).map(|b| {
            use base64::Engine;
            format!("data:image/png;base64,{}", base64::engine::general_purpose::STANDARD.encode(b))
        })
    }
    #[cfg(not(windows))]
    {
        let _ = exe;
        None
    }
}

/// The microphones dictation can listen with (Settings → Dictation → Microphone): {default, devices}. The choice is
/// `record.dictation.mic` (a device's name; unset: the system's default input).
#[tauri::command(async)]
pub fn dictation_mics() -> Value {
    #[cfg(windows)]
    {
        use cpal::traits::{DeviceTrait, HostTrait};
        let host = cpal::default_host();
        let default = host.default_input_device().and_then(|d| d.name().ok());
        let devices: Vec<String> = host
            .input_devices()
            .map(|it| it.filter_map(|d| d.name().ok()).collect())
            .unwrap_or_default();
        json!({"default": default, "devices": devices})
    }
    #[cfg(not(windows))]
    json!({"default": null, "devices": []})
}

#[cfg(test)]
mod disk_tests {
    use super::*;

    #[test]
    fn unpacking_says_how_far_it_is() {
        assert_eq!(unpacked("  unpacking 40%"), Some(40));
        assert_eq!(unpacked("unpacking fun-asr-nano"), None);
        assert_eq!(unpacked("  412/950 MB"), None);
    }

    #[test]
    fn a_download_needs_its_size_and_two_gigabytes() {
        assert_eq!(disk_short(2468.0, Some(10_240.0)), None);
        assert_eq!(disk_short(2468.0, Some(4096.0)).as_deref(), Some("disk_full:4516:4096"));
        assert_eq!(disk_short(2468.0, None), None, "unreadable: never refused on a guess");
        assert_eq!(disk_short(0.0, Some(0.0)), None, "nothing to fetch");
        #[cfg(any(windows, target_os = "linux"))]
        assert!(free_mb(&std::env::temp_dir().join("no/such/dir")).is_some_and(|f| f > 0.0));
    }
}
