//! Cloud services on Windows / Linux (the Mac's CloudStore; docs/design/dictation.md §Cloud polish): `record.cloud`
//! {"v": 2, "services": [{"id", "preset", "region"?, "base_url"?, "name"?}], "jobs": {"polish" | "translate" |
//! "vision": {"service", "model"?} | "local"}} — the same file and shape as the Mac — and each service's key in the
//! system's own store, never in a file: Windows Credential Manager ("Blurt Cloud Polish/<service id>"). The key goes
//! to the local polish server with each request (`payload`), which sends it on to the service.
//!
//! A job left on Auto uses the first connected service with a key and that preset's measured default
//! (CloudCurated.measuredDefault): DeepSeek V4.1 Flash — `deepseek-flash` on deepseek.com, `deepseek-v4.1-flash` on
//! Model Studio — and Model Studio's `qwen3.6-flash` for reading screens.

use serde_json::{json, Value};

use crate::settings;

pub const JOBS: [&str; 3] = ["polish", "translate", "vision"];

/// The jobs one Custom Model save puts on its model: `jobs` when given (Add Cloud Model's 用于 boxes for a service Blurt
/// never measured), else the one `job` (a job row's Advanced → Custom Model…). Each a known job, each once, in the
/// order given; none is an error.
pub fn job_list(job: Option<&str>, jobs: Option<&[String]>) -> Result<Vec<String>, String> {
    let given: Vec<&str> = match jobs {
        Some(js) => js.iter().map(String::as_str).collect(),
        None => job.into_iter().collect(),
    };
    let mut out: Vec<String> = Vec::new();
    for j in given {
        if !JOBS.contains(&j) {
            return Err(format!("unknown job {j}"));
        }
        if !out.iter().any(|x| x == j) {
            out.push(j.to_string());
        }
    }
    if out.is_empty() {
        return Err("give a job".into());
    }
    Ok(out)
}
#[cfg(windows)]
const TARGET: &str = "Blurt Cloud Polish";

/// A service's preset (the Mac's CloudPreset.all, CloudServices.swift): its protocol and its address per region —
/// one address, a mainland-China and an international one, or none (the user's own: custom-openai / custom-anthropic,
/// whose service keeps its `base_url`). The addresses are the only hosts a key ever goes to.
pub struct Preset {
    pub id: &'static str,
    pub protocol: &'static str,
    /// (region "china" | "global" | None, base URL)
    pub endpoints: &'static [(Option<&'static str>, &'static str)],
}

impl Preset {
    /// the user's own address (no preset address)
    pub fn custom(&self) -> bool {
        self.endpoints.is_empty()
    }
    /// two addresses: the service keeps its region
    pub fn regional(&self) -> bool {
        self.endpoints.len() > 1
    }
    /// The address for a region: that region's, else the first (a service saved without a region).
    pub fn base(&self, region: Option<&str>) -> Option<&'static str> {
        self.endpoints
            .iter()
            .find(|(r, _)| region.is_some() && *r == region)
            .or_else(|| self.endpoints.first())
            .map(|(_, b)| *b)
    }
}

const CN: Option<&str> = Some("china");
const GL: Option<&str> = Some("global");

/// In the Mac's order. Volcengine Speech (speech only, a websocket) isn't here: it has no text models.
pub const PRESETS: &[Preset] = &[
    Preset { id: "deepseek", protocol: "openai", endpoints: &[(None, "https://api.deepseek.com")] },
    Preset {
        id: "dashscope",
        protocol: "openai",
        endpoints: &[
            (CN, "https://dashscope.aliyuncs.com/compatible-mode/v1"),
            (GL, "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"),
        ],
    },
    Preset {
        id: "volcengine",
        protocol: "openai",
        endpoints: &[(CN, "https://ark.cn-beijing.volces.com/api/v3"), (GL, "https://ark.ap-southeast.bytepluses.com/api/v3")],
    },
    Preset { id: "moonshot", protocol: "openai", endpoints: &[(CN, "https://api.moonshot.cn/v1"), (GL, "https://api.moonshot.ai/v1")] },
    Preset {
        id: "zhipu",
        protocol: "openai",
        endpoints: &[(CN, "https://open.bigmodel.cn/api/paas/v4"), (GL, "https://api.z.ai/api/paas/v4")],
    },
    // a Token Plan (subscription) key — sk-cp- — works on the same addresses as a pay-as-you-go one
    Preset { id: "minimax", protocol: "openai", endpoints: &[(CN, "https://api.minimax.cn/v1"), (GL, "https://api.minimax.io/v1")] },
    Preset { id: "xiaomi", protocol: "openai", endpoints: &[(None, "https://api.xiaomimimo.com/v1")] },
    Preset { id: "openai", protocol: "openai", endpoints: &[(None, "https://api.openai.com/v1")] },
    Preset { id: "groq", protocol: "openai", endpoints: &[(None, "https://api.groq.com/openai/v1")] },
    Preset { id: "anthropic", protocol: "anthropic", endpoints: &[(None, "https://api.anthropic.com")] },
    Preset { id: "gemini", protocol: "openai", endpoints: &[(None, "https://generativelanguage.googleapis.com/v1beta/openai")] },
    Preset { id: "openrouter", protocol: "openai", endpoints: &[(None, "https://openrouter.ai/api/v1")] },
    Preset { id: "custom-openai", protocol: "openai", endpoints: &[] },
    Preset { id: "custom-anthropic", protocol: "anthropic", endpoints: &[] },
];

pub fn preset(id: &str) -> Option<&'static Preset> {
    PRESETS.iter().find(|p| p.id == id)
}

/// A free id for a new service of a preset (the Mac's CloudService.newID): the preset's own, else "<preset>-2", "-3"…;
/// the user's own services "custom-1", "custom-2"…
pub fn new_id(preset_id: &str, taken: &[String]) -> String {
    let custom = preset_id.starts_with("custom");
    let stem = if custom { "custom" } else { preset_id };
    if !custom && !taken.iter().any(|t| t == stem) {
        return stem.to_string();
    }
    let mut n = if custom { 1 } else { 2 };
    while taken.iter().any(|t| *t == format!("{stem}-{n}")) {
        n += 1;
    }
    format!("{stem}-{n}")
}

/// A service's address and protocol: its own base URL when it has one, else its preset's for its region. An unknown
/// preset (an older or newer Blurt's) is sent as OpenAI-compatible to its own address.
pub fn address(svc: &Value) -> (String, &'static str) {
    let p = preset(svc["preset"].as_str().unwrap_or(""));
    let own = svc["base_url"].as_str().map(str::trim).filter(|b| !b.is_empty());
    let base = own
        .map(str::to_string)
        .or_else(|| p.and_then(|p| p.base(svc["region"].as_str())).map(str::to_string))
        .unwrap_or_default();
    (base, p.map_or("openai", |p| p.protocol))
}

/// The request's `cloud` object for polish.py / polish_cloud.py (polish_cloud.settings) for one service and model.
pub fn request(svc: &Value, model: &str, key: &str) -> Value {
    let (base_url, proto) = address(svc);
    json!({"provider": svc["preset"].as_str().unwrap_or("custom"), "service": svc["id"], "base_url": base_url,
           "model": model, "protocol": proto, "key": key, "translate_model": model, "vision_model": model})
}

/// What keeps a Custom Model's Save from even testing (the Mac's CloudCustom.problem), as the failure's code: the
/// address (https, or http only to this computer), the model id, the key (none typed and none saved, or one no key can
/// be). None: Save may test.
pub fn custom_problem(base_url: &str, model: &str, typed_key: &str, key_saved: bool) -> Option<&'static str> {
    if !valid_address(base_url) {
        return Some("address");
    }
    if !valid_model_id(model.trim()) {
        return Some("model_id");
    }
    key_problem(typed_key, key_saved)
}

/// A key that can't be one, or none at all (the Mac's CloudKeyCheck.problem), as the failure's code.
pub fn key_problem(typed_key: &str, key_saved: bool) -> Option<&'static str> {
    let k = typed_key.trim();
    if k.is_empty() {
        return (!key_saved).then_some("no_key");
    }
    if k.chars().any(char::is_whitespace) {
        return Some("key_spaces");
    }
    // printable ASCII only: an HTTP header can't carry anything else
    if k.chars().any(|c| !c.is_ascii_graphic()) {
        return Some("key_characters");
    }
    None
}

/// A server on this computer (Ollama, LM Studio, llama.cpp): the text stays here, and it asks for no key.
pub fn on_this_computer(address: &str) -> bool {
    valid_address(&address.trim().to_ascii_lowercase().replacen("https://", "http://", 1))
}

/// The key as typed; NO_KEY when there is none and the server is on this computer (the Mac's CloudCustom.key).
pub fn typed_key(typed: &str, address: &str) -> String {
    let k = typed.trim();
    if k.is_empty() && on_this_computer(address) { NO_KEY.into() } else { k.into() }
}

/// What a server without keys is sent, and what is kept for it: a service without a key counts as not set up.
const NO_KEY: &str = "none";

/// An address a key may go to: https, or http only to this computer (a local server).
pub fn valid_address(s: &str) -> bool {
    let s = s.trim();
    let (scheme, rest) = match s.split_once("://") {
        Some(x) => x,
        None => return false,
    };
    let host_port = rest.split(['/', '?', '#']).next().unwrap_or("");
    let host = if host_port.starts_with('[') {
        host_port.split(']').next().map(|h| format!("{h}]")).unwrap_or_default()
    } else {
        host_port.split(':').next().unwrap_or("").to_string()
    };
    if host.is_empty() || host.contains('@') || host.contains(' ') {
        return false;
    }
    match scheme.to_ascii_lowercase().as_str() {
        "https" => true,
        "http" => ["localhost", "127.0.0.1", "[::1]"].contains(&host.as_str()),
        _ => false,
    }
}

/// A model id as services write them: letters, digits and . _ - : / @ + (OpenRouter's "vendor/model"), up to 100.
pub fn valid_model_id(s: &str) -> bool {
    let mut cs = s.chars();
    matches!(cs.next(), Some(c) if c.is_ascii_alphanumeric())
        && s.len() <= 100
        && cs.all(|c| c.is_ascii_alphanumeric() || "._:/@+-".contains(c))
}

pub fn measured_default(preset: &str, job: &str) -> Option<&'static str> {
    match (preset, job) {
        ("deepseek", "vision") => None, // DeepSeek reads no pictures
        ("deepseek", _) => Some("deepseek-flash"),
        ("dashscope", "vision") => Some("qwen3.6-flash"),
        ("dashscope", _) => Some("deepseek-v4.1-flash"),
        _ => None,
    }
}

/// The model a service's Test asks (the Mac's CloudServiceSheetModel.testModel): Blurt's measured one there, polish's
/// first, else one a job uses on it. None: nothing to ask.
pub fn check_model(setup: &Value, svc: &Value) -> Option<String> {
    let p = svc["preset"].as_str().unwrap_or("");
    JOBS.iter().find_map(|j| measured_default(p, j)).map(String::from).or_else(|| {
        JOBS.iter().find_map(|j| {
            let c = &setup["jobs"][*j];
            let m = c["model"].as_str().map(str::trim).filter(|m| !m.is_empty())?;
            (c["service"] == svc["id"]).then(|| m.to_string())
        })
    })
}

/// A connected service as its sheet would save it (the Mac's CloudServiceSheetModel.service): the same id, so the jobs
/// on it stay; the preset's own address is kept as none, it follows the region; only the user's own has a name.
pub fn edited(svc: &Value, region: Option<&str>, base_url: Option<&str>, name: Option<&str>) -> Value {
    let mut s = svc.clone();
    let Some(o) = s.as_object_mut() else { return s };
    let p = preset(svc["preset"].as_str().unwrap_or(""));
    if let Some(r) = region.filter(|r| p.is_some_and(Preset::regional) && ["china", "global"].contains(r)) {
        o.insert("region".into(), json!(r));
    }
    if let Some(b) = base_url.map(str::trim) {
        let own = p.and_then(|p| p.base(o.get("region").and_then(Value::as_str)));
        if b.is_empty() || Some(b) == own {
            o.remove("base_url");
        } else {
            o.insert("base_url".into(), json!(b));
        }
    }
    if let Some(n) = name.map(str::trim).filter(|_| p.is_some_and(Preset::custom)) {
        if n.is_empty() {
            o.remove("name");
        } else {
            o.insert("name".into(), json!(n));
        }
    }
    s
}

/// A check's answer for the page: how long it took, or why it failed. Nothing else of it: a service's own words could
/// repeat the key.
pub fn answer(v: &Value) -> Value {
    if v["ok"] == json!(true) {
        return json!({"ok": true, "ms": v["ms"]});
    }
    json!({"ok": false, "code": v["code"].as_str().filter(|c| !c.is_empty()).unwrap_or("error")})
}

/// Save a service's sheet. A new key (`secret`) is tried first and stored only when it works; without one the saved key
/// stays and nothing is asked. `check` says None when the service has no model to ask: the key is then saved as typed,
/// as on the Mac. Nothing changed: nothing is written.
pub fn save_edit(
    old: &Value,
    new: Value,
    secret: Option<&str>,
    check: impl FnOnce() -> Result<Option<Value>, String>,
    store: impl FnOnce(Value, Option<&str>) -> Result<(), String>,
) -> Result<Value, String> {
    let mut out = json!({"ok": true});
    if secret.is_some() || address(&new).0 != address(old).0 {
        if let Some(v) = check()? {
            out = answer(&v);
            if out["ok"] != json!(true) {
                return Ok(out);
            }
        }
    }
    if secret.is_some() || new != *old {
        store(new, secret)?;
    }
    Ok(out)
}

/// Model Studio's speech model for its recogniser (`asr.cloud["qwen3-asr-flash"].model`, the Mac's CloudSpeech
/// storage; None = Qwen3-ASR Flash, the default): one of the measured speech models (curated.json `speech`).
pub fn dashscope_speech_model() -> Option<String> {
    settings::read_config()
        .pointer("/asr/cloud/qwen3-asr-flash/model")
        .and_then(Value::as_str)
        .map(str::trim)
        .filter(|m| !m.is_empty())
        .map(str::to_string)
}

pub fn setup() -> Value {
    settings::read_config()
        .pointer("/record/cloud")
        .cloned()
        .unwrap_or_else(|| json!({"v": 2, "services": [], "jobs": {}}))
}

fn save(cloud: Value) -> Result<(), String> {
    // read-modify-write under the config lock (settings::update: an unparseable config.json is never overwritten)
    settings::update(|cfg| {
        if cfg.get("record").and_then(Value::as_object).is_none() {
            cfg["record"] = json!({});
        }
        cfg["record"]["cloud"] = cloud;
    })
    .map(|_| ())
}

/// The service and model a job runs on, or None (local / nothing connected).
pub fn route(job: &str) -> Option<(Value, String)> {
    route_in(&setup(), job, &|id| key(id).is_some())
}

fn route_in(s: &Value, job: &str, has_key: &dyn Fn(&str) -> bool) -> Option<(Value, String)> {
    match s.pointer(&format!("/jobs/{job}")) {
        Some(Value::String(x)) if x == "local" => None,
        Some(Value::Object(o)) => {
            let id = o.get("service")?.as_str()?;
            let svc = s["services"].as_array()?.iter().find(|x| x["id"] == json!(id))?.clone();
            let model = o
                .get("model")
                .and_then(Value::as_str)
                .filter(|m| !m.trim().is_empty())
                .map(String::from)
                .or_else(|| {
                    measured_default(svc["preset"].as_str().unwrap_or(""), job).map(String::from)
                })?;
            has_key(id).then_some((svc, model))
        }
        _ => auto_in(s, job, has_key),
    }
}

/// What Auto picks: the first connected service with a key and a measured default for the job.
fn auto_in(s: &Value, job: &str, has_key: &dyn Fn(&str) -> bool) -> Option<(Value, String)> {
    s["services"].as_array()?.iter().find_map(|svc| {
        let m = measured_default(svc["preset"].as_str().unwrap_or(""), job)?;
        has_key(svc["id"].as_str()?).then(|| (svc.clone(), m.to_string()))
    })
}

/// A voice edit's service: polish's, else translate's, else the one Auto would pick for polish. No model on this computer
/// was measured for it, so "polish on this computer" doesn't mean "no edits": the edit key is its own ask
/// (docs/design/voice-edit.md; the Mac's DictationCloud.editPayload).
fn edit_route_in(s: &Value, has_key: &dyn Fn(&str) -> bool) -> Option<(Value, String)> {
    route_in(s, "polish", has_key).or_else(|| route_in(s, "translate", has_key)).or_else(|| auto_in(s, "polish", has_key))
}

/// The request's `cloud` object for polish.py (polish_cloud.settings), with the key; None: the job stays local.
pub fn payload(job: &str) -> Option<Value> {
    with_key(route(job)?)
}

/// The `cloud` object of polish.py's `edit`; None: no service connected that can do it.
pub fn edit_payload() -> Option<Value> {
    with_key(edit_route_in(&setup(), &|id| key(id).is_some())?)
}

fn with_key((svc, model): (Value, String)) -> Option<Value> {
    let k = key(svc["id"].as_str()?)?;
    Some(request(&svc, &model, &k))
}

/// The cloud speech keys for the speech server (transcribe.py reads them from its environment, as the Mac's app sets
/// them from the Keychain): a connected Model Studio service is Qwen3-ASR Flash's key (`DASHSCOPE_API_KEY`, its own
/// address when one was set); every OpenAI-compatible one with its own address and key (`BLURT_ASR_SERVICES`), so a model
/// goes nowhere but to the service in its id. Only for transcribe.py — never in the environment of anything else Blurt starts.
pub fn speech_env() -> Vec<(&'static str, String)> {
    if move_speech() {
        // a speech server started before the key could be read doesn't have it: the next take starts another
        std::thread::spawn(super::commands::restart_asr);
    }
    server_env()
}

/// The same for the speech server itself, as it starts.
pub fn server_env() -> Vec<(&'static str, String)> {
    move_speech();
    let mut out = vec![];
    let mut heard: Vec<Value> = vec![];
    if let Some(o) = speech_only() {
        // another company's key in the user's environment never takes its place (transcribe.py env_keys)
        out.push(("BLURT_ASR_ONLY", o));
    }
    for svc in setup()["services"].as_array().cloned().unwrap_or_default() {
        let (Some(id), Some(p)) = (svc["id"].as_str(), svc["preset"].as_str()) else { continue };
        let Some(k) = key(id) else { continue };
        let base = other_address(&svc);
        match p {
            "dashscope" if !out.iter().any(|(n, _)| *n == "DASHSCOPE_API_KEY") => {
                out.push(("DASHSCOPE_API_KEY", k));
                if let Some(b) = base {
                    out.push(("DASHSCOPE_BASE_URL", b));
                }
                if let Some(m) = dashscope_speech_model() {
                    out.push(("DASHSCOPE_ASR_MODEL", m));
                }
            }
            // Volcengine Speech: one stored item "<App ID>:<Access Token>" (the Mac's VolcengineSpeech.credential);
            // the Mac's preset is "volcengine-speech" ("volcengine" alone is its Ark text service)
            "volcengine-speech" | "volcengine" if !out.iter().any(|(n, _)| *n == "VOLC_APP_ID") => {
                if let Some((app_id, token)) = volc_split(&k) {
                    out.push(("VOLC_APP_ID", app_id));
                    out.push(("VOLC_ACCESS_TOKEN", token));
                }
            }
            // a key no request can carry is never sent
            p if by_service(p) && key_problem(&k, false).is_none() => {
                heard.push(json!({"id": id, "base_url": address(&svc).0, "key": k, "models": speech_models(&svc)}));
            }
            _ => {}
        }
    }
    if !heard.is_empty() {
        out.push(("BLURT_ASR_SERVICES", json!(heard).to_string()));
    }
    out
}

// ------------------------------------------------------------------ speech on a connected service (the Mac's CloudSpeechModels)

/// The recogniser that runs on the keys of the user's own environment (`GROQ_API_KEY`…).
const OPENAI_COMPATIBLE: &str = "openai-compatible";
/// A speech model on a connected service: "cloud:<service id>:<model>" (transcribe.py `service_entry`).
const SERVICE_MODEL: &str = "cloud:";

pub fn speech_model_id(service: &str, model: &str) -> String {
    format!("{SERVICE_MODEL}{service}:{}", model.trim())
}

/// A recogniser of this kind is a cloud service's (asr_models.json's `local: false` entries, and the services' models).
pub fn cloud_recognizer(id: &str) -> bool {
    ["qwen3-asr-flash", "volcengine-seedasr", OPENAI_COMPATIBLE].contains(&id) || id.starts_with(SERVICE_MODEL)
}

/// Its speech is asked by "cloud:<service>:<model>" (OpenAI's /audio/transcriptions), not by a recogniser of its own.
pub fn by_service(preset: &str) -> bool {
    ["openai", "groq", "custom-openai"].contains(&preset)
}

/// The service's own recognition models, its default first; only at its own address (a relay may have others).
fn known_speech(svc: &Value) -> &'static [&'static str] {
    let p = svc["preset"].as_str().unwrap_or("");
    let home = preset(p).and_then(|p| p.base(None));
    if !home.is_some_and(|h| same_service(h, &address(svc).0)) {
        return &[];
    }
    match p {
        "openai" => &["gpt-transcribe", "whisper-1"],
        "groq" => &["whisper-large-v3-turbo", "whisper-large-v3"],
        _ => &[],
    }
}

/// The models the recognition menus list for a service: its default, then the ones added on it.
pub fn speech_models(svc: &Value) -> Vec<String> {
    let mut out: Vec<String> = known_speech(svc).iter().take(1).map(|m| m.to_string()).collect();
    for m in svc["models"]["speech"].as_array().into_iter().flatten().filter_map(Value::as_str) {
        if !out.iter().any(|x| x == m) {
            out.push(m.to_string());
        }
    }
    out
}

/// A model added on a service for a job (`models`: {job: [ids]}, the newest last): at most five are kept, the oldest go.
pub fn add_model(svc: &mut Value, job: &str, model: &str) {
    let m = model.trim();
    if m.is_empty() {
        return;
    }
    if !svc["models"].is_object() {
        svc["models"] = json!({});
    }
    let mut ids: Vec<String> = svc["models"][job].as_array().into_iter().flatten().filter_map(Value::as_str).filter(|x| *x != m).map(String::from).collect();
    ids.push(m.to_string());
    let from = ids.len().saturating_sub(5);
    svc["models"][job] = json!(ids[from..]);
}

/// A service is added for one job (its row's Add Cloud Model…): the others on Auto that it could take stay where they run
/// now, by name, so a key added for speech doesn't also send the text or the screenshots there (the Mac's CuratedPin.others).
/// `except`: the job it is added for.
pub fn pin_others(setup: &Value, svc: &Value, except: Option<&str>, has_key: &dyn Fn(&str) -> bool) -> Value {
    let mut out = setup.clone();
    let id = svc["id"].as_str().unwrap_or("");
    for j in JOBS.iter().filter(|j| Some(**j) != except) {
        if setup.pointer(&format!("/jobs/{j}")).is_some_and(|c| !c.is_null()) {
            continue;
        }
        // where it runs without this service, also when that one is listed and its key was missing
        let now = auto_in(setup, j, &|x| x != id && has_key(x));
        if *j == "translate" && except == Some("polish") && now.is_none() {
            continue; // with no service of its own, translation follows polish (engine.rs, screen_text/flow.rs)
        }
        // it could take the job, now or once the other service is gone
        if measured_default(svc["preset"].as_str().unwrap_or(""), j).is_none() {
            continue;
        }
        if !out["jobs"].is_object() {
            out["jobs"] = json!({});
        }
        if now.is_none() {
            pin(&mut out, j);
        } else if let Some((s, m)) = now {
            out["jobs"][*j] = json!({"service": s["id"], "model": m});
        }
    }
    out
}

/// A job kept off by Blurt, not by the user (`pinned`): a service added for everything takes it up (`lift`).
fn pin(cloud: &mut Value, job: &str) {
    if !cloud["jobs"].is_object() {
        cloud["jobs"] = json!({});
    }
    cloud["jobs"][job] = json!("local");
    if !cloud["pinned"].is_array() {
        cloud["pinned"] = json!([]);
    }
    if let Some(p) = cloud["pinned"].as_array_mut().filter(|p| !p.contains(&json!(job))) {
        p.push(json!(job));
    }
}

/// A job's choice in record.cloud: a service's model, or Automatic. It is the user's now.
pub fn choose(cloud: &mut Value, job: &str, choice: Option<Value>) {
    if !cloud["jobs"].is_object() {
        cloud["jobs"] = json!({});
    }
    match (choice, cloud["jobs"].as_object_mut()) {
        (Some(c), Some(o)) => drop(o.insert(job.into(), c)),
        (None, Some(o)) => drop(o.remove(job)),
        _ => {}
    }
    unpin(cloud, job);
    cloud["v"] = json!(2);
}

fn unpin(cloud: &mut Value, job: &str) {
    let left = cloud["pinned"].as_array_mut().map(|p| {
        p.retain(|x| x != job);
        p.len()
    });
    if let (Some(0), Some(o)) = (left, cloud.as_object_mut()) {
        o.remove("pinned");
    }
}

/// A service is added for everything (the services' own row): the jobs kept off by another key go on it where it has a measured
/// model, as they would have on Auto — and on no service added before for something else (the Mac's CuratedPin.lift).
fn lift(cloud: &mut Value, svc: &Value) {
    let kept: Vec<String> = cloud["pinned"].as_array().into_iter().flatten().filter_map(Value::as_str).map(String::from).collect();
    for j in kept.iter().filter(|j| cloud["jobs"][j.as_str()] == "local").cloned().collect::<Vec<_>>() {
        if let Some(m) = measured_default(svc["preset"].as_str().unwrap_or(""), &j) {
            choose(cloud, &j, Some(json!({"service": svc["id"], "model": m})));
        }
    }
}

/// What the add window saves, in one write: the service (`new`: its id is made here; `fresh`: its key, stored first, so a store
/// that refuses changes nothing), the models it was asked for, and the other jobs kept where they are.
pub struct Adding<'a> {
    pub svc: Value,
    pub new: bool,
    pub fresh: Option<&'a str>,
    /// the row it was opened from
    pub row: Option<&'a str>,
    pub jobs: &'a [String],
    pub model: &'a str,
    pub speech_model: Option<&'a str>,
}

/// → the service's id
pub fn add(mut a: Adding) -> Result<String, String> {
    let preset = a.svc["preset"].as_str().unwrap_or("").to_string();
    if a.new {
        a.svc["id"] = json!(new_id(&preset, &taken_ids(&settings::read_config())));
    }
    let id = a.svc["id"].as_str().filter(|i| !i.is_empty()).ok_or("no service id")?.to_string();
    if let Some(k) = a.fresh {
        store_key(&id, k)?;
    }
    settings::update(|cfg| add_in(cfg, &a, &|x| key(x).is_some()))?;
    Ok(id)
}

fn add_in(cfg: &mut Value, a: &Adding, has_key: &dyn Fn(&str) -> bool) {
    let mut cloud = cfg.pointer("/record/cloud").cloned().filter(Value::is_object).unwrap_or_else(|| json!({"v": 2, "services": [], "jobs": {}}));
    let services = cloud["services"].as_array().cloned().unwrap_or_default();
    let mut svc = a.svc.clone();
    // the models added on it meanwhile stay
    if let Some(now) = services.iter().find(|s| s["id"] == svc["id"]) {
        if let (Some(o), Some(m)) = (svc.as_object_mut(), now.get("models")) {
            o.insert("models".into(), m.clone());
        }
    }
    let preset = svc["preset"].as_str().unwrap_or("").to_string();
    for j in a.jobs.iter().filter(|j| measured_default(&preset, j) != Some(a.model.trim())) {
        add_model(&mut svc, j, a.model);
    }
    if let Some(m) = a.speech_model.filter(|_| by_service(&preset)) {
        add_model(&mut svc, "speech", m);
    }
    if a.fresh.is_some() {
        match a.row {
            Some(r) => cloud = pin_others(&cloud, &svc, Some(r).filter(|r| JOBS.contains(r)), has_key),
            None if a.jobs.is_empty() && a.speech_model.is_none() => lift(&mut cloud, &svc),
            None => {}
        }
    }
    if preset == "openai" && !services.iter().any(|s| s["preset"] == "openai") {
        mark_moved(cfg);
    }
    for j in a.jobs {
        choose(&mut cloud, j, Some(json!({"service": svc["id"], "model": a.model.trim()})));
    }
    if !cfg["record"].is_object() {
        cfg["record"] = json!({});
    }
    cfg["record"]["cloud"] = with_service(cloud, svc);
}

/// The same service: scheme, host and port (the Mac's CloudSpeechKeys.sameService).
pub fn same_service(a: &str, b: &str) -> bool {
    fn at(s: &str) -> Option<(String, String)> {
        let (scheme, rest) = s.trim().split_once("://")?;
        let scheme = scheme.to_lowercase();
        let host = rest.split(['/', '?', '#']).next()?.rsplit('@').next()?.to_lowercase();
        let host = host.strip_suffix(if scheme == "http" { ":80" } else { ":443" }).unwrap_or(&host).to_string();
        (!host.is_empty()).then_some((scheme, host))
    }
    at(a).is_some() && at(a) == at(b)
}

/// Until 1.5.2 a connected OpenAI's key was the OpenAI-compatible recogniser's, before any in the environment: its address
/// while a job is still on that recogniser (`move_speech` couldn't move it: no key). One connected later isn't
/// (`moved`, written once this is settled): such a job is then on the environment's key, which may be another company's.
fn old_openai(cfg: &Value) -> Option<Value> {
    if !speech_in_use(cfg) || cfg.pointer("/asr/cloud/moved") == Some(&json!(true)) {
        return None;
    }
    cfg.pointer("/record/cloud/services")?.as_array()?.iter().find(|s| s["preset"] == "openai").cloned()
}

/// The one company a process that may run transcribe.py without the keys (an agent) may use, when there is only one.
pub fn speech_only() -> Option<String> {
    old_openai(&settings::read_config()).map(|s| address(&s).0)
}

/// Once: the jobs that used the connected OpenAI's key name it (the Mac's CloudSpeech.moveToServices). At launch, and before the
/// speech server gets its keys while the key couldn't be read (a keyring still locked at login).
/// → a job moved
pub fn move_speech() -> bool {
    let cfg = settings::read_config();
    let openai = cfg.pointer("/record/cloud/services").and_then(Value::as_array).into_iter().flatten().any(|s| s["preset"] == "openai");
    if !openai || cfg.pointer("/asr/cloud/moved") == Some(&json!(true)) {
        return false;
    }
    let old = old_openai(&cfg);
    if old.as_ref().is_some_and(|s| s["id"].as_str().and_then(key).is_none()) {
        return false;
    }
    settings::update(move_speech_in).is_ok() && old.is_some()
}

/// Settled: a job on the OpenAI-compatible recogniser from now on is on the environment's key.
fn mark_moved(cfg: &mut Value) {
    if !cfg["asr"].is_object() {
        cfg["asr"] = json!({});
    }
    if !cfg["asr"]["cloud"].is_object() {
        cfg["asr"]["cloud"] = json!({});
    }
    cfg["asr"]["cloud"]["moved"] = json!(true);
}

fn move_speech_in(cfg: &mut Value) {
    let Some(mut svc) = old_openai(cfg) else { return mark_moved(cfg) };
    let by_hand = backend_openai(cfg);
    let own = cfg.pointer("/asr/model").and_then(Value::as_str).map(str::trim).filter(|m| by_hand && valid_model_id(m)).map(String::from);
    let model = own.or_else(|| speech_models(&svc).first().cloned()).unwrap_or_else(|| "whisper-1".into());
    add_model(&mut svc, "speech", &model);
    let to = json!(speech_model_id(svc["id"].as_str().unwrap_or(""), &model));
    if cfg.pointer("/record/dictation/asr_model") == Some(&json!(OPENAI_COMPATIBLE)) {
        cfg["record"]["dictation"]["asr_model"] = to.clone();
    }
    for v in cfg.pointer_mut("/asr/models").and_then(Value::as_object_mut).into_iter().flat_map(|m| m.values_mut()) {
        if v == OPENAI_COMPATIBLE {
            *v = to.clone();
        }
    }
    if by_hand {
        if !cfg["asr"]["models"].is_object() {
            cfg["asr"]["models"] = json!({});
        }
        for p in ["batch", "live", "note"] {
            if cfg["asr"]["models"][p].is_null() {
                cfg["asr"]["models"][p] = to.clone();
            }
        }
    }
    let s = with_service(cfg["record"]["cloud"].clone(), svc);
    cfg["record"]["cloud"] = s;
    mark_moved(cfg);
}

/// The saved key may go to the edited address: the same service, or another of the preset's own (its other region).
pub fn key_fits(old: &Value, new: &Value) -> bool {
    let (a, b) = (address(old).0, address(new).0);
    let own = |x: &str| preset(old["preset"].as_str().unwrap_or("")).is_some_and(|p| p.endpoints.iter().any(|(_, e)| same_service(e, x)));
    same_service(&a, &b) || own(&a) && own(&b)
}

/// A job is on the OpenAI-compatible recogniser.
fn speech_in_use(cfg: &Value) -> bool {
    cfg.pointer("/record/dictation/asr_model").is_some_and(|m| m == OPENAI_COMPATIBLE)
        || cfg.pointer("/asr/models").and_then(Value::as_object).is_some_and(|m| m.values().any(|v| v == OPENAI_COMPATIBLE))
        || backend_openai(cfg)
}

/// `asr.backend: "openai"`, set by hand in config.json: every job without a model of its own is on it (transcribe.py is_auto).
fn backend_openai(cfg: &Value) -> bool {
    cfg.pointer("/asr/backend").is_some_and(|b| b == "openai") && cfg.pointer("/asr/auto") != Some(&json!(true))
}

/// A service's address when it isn't the one the speech server uses by itself (its preset's first): its own, or its
/// other region's.
pub fn other_address(svc: &Value) -> Option<String> {
    let (a, _) = address(svc);
    let first = preset(svc["preset"].as_str().unwrap_or("")).and_then(|p| p.base(None));
    (!a.is_empty() && Some(a.as_str()) != first).then_some(a)
}

/// The Volcengine pair from its stored item: "<App ID>:<Access Token>" — an App ID never has a ":", a token may, so it
/// goes last (the Mac's VolcengineSpeech.split). None: not a pair.
pub fn volc_split(credential: &str) -> Option<(String, String)> {
    let (a, t) = credential.trim().split_once(':')?;
    let (a, t) = (a.trim(), t.trim());
    (!a.is_empty() && !t.is_empty()).then(|| (a.to_string(), t.to_string()))
}

/// One of the curated services as the Add sheet saves it, its region with it.
pub fn added(preset_id: &str, region: Option<&str>, base_url: Option<&str>) -> Value {
    edited(&json!({"id": preset_id, "preset": preset_id}), region, base_url, None)
}

/// Save a service as given ({"id", "preset", "region"?, "base_url"?, "name"?}, replacing one with its id) and, when a
/// key comes with it, its key.
pub fn connect_service(svc: Value, key_value: Option<&str>) -> Result<String, String> {
    let id = svc["id"].as_str().filter(|i| !i.is_empty()).ok_or("no service id")?.to_string();
    let k = key_value.map(str::trim);
    if k == Some("") {
        return Err("empty key".into());
    }
    let before = setup();
    let there = before["services"].as_array().into_iter().flatten().any(|s| s["preset"] == "openai");
    let opened = svc["preset"] == "openai" && !there;
    if let Some(k) = k {
        store_key(&id, k)?;
    }
    settings::update(|c| {
        if opened {
            mark_moved(c);
        }
        if !c["record"].is_object() {
            c["record"] = json!({});
        }
        let now = c["record"]["cloud"].clone();
        let now = if now.is_object() { now } else { before };
        // connected again (an agent's setup): the models added on it stay
        let mut svc = svc;
        let there = now["services"].as_array().into_iter().flatten().find(|s| s["id"] == svc["id"]).and_then(|s| s.get("models")).cloned();
        if let (Some(m), None, Some(o)) = (there, svc.get("models"), svc.clone().as_object_mut()) {
            o.insert("models".into(), m);
            svc = json!(o);
        }
        c["record"]["cloud"] = with_service(now, svc);
    })?;
    Ok(id)
}

/// The services with this one in: in the place of the one with its id (Automatic takes the first connected service, so
/// an edit must not move it), else last. The jobs stay.
fn with_service(mut s: Value, svc: Value) -> Value {
    let mut services: Vec<Value> = s["services"].as_array().cloned().unwrap_or_default();
    match services.iter().position(|x| x["id"] == svc["id"]) {
        Some(i) => services[i] = svc,
        None => services.push(svc),
    }
    s["services"] = json!(services);
    s["v"] = json!(2);
    if s.get("jobs").is_none() {
        s["jobs"] = json!({});
    }
    s
}

/// The ids a new service can't have: the services there, and those a speech job still names after its service was removed —
/// its recordings must not go to whoever is added next.
pub fn taken_ids(cfg: &Value) -> Vec<String> {
    let services = cfg.pointer("/record/cloud/services").and_then(Value::as_array).into_iter().flatten().filter_map(|s| s["id"].as_str());
    let jobs = cfg.pointer("/asr/models").and_then(Value::as_object).into_iter().flat_map(|m| m.values()).chain(cfg.pointer("/record/dictation/asr_model"));
    let named = jobs.filter_map(Value::as_str).filter_map(|m| m.strip_prefix(SERVICE_MODEL)?.split(':').next());
    services.chain(named).map(String::from).collect()
}

pub fn disconnect(id: &str) -> Result<(), String> {
    // a speech job still on it by its old name: named, so no other company's key takes its place
    if old_openai(&settings::read_config()).is_some_and(|s| s["id"] == json!(id)) {
        settings::update(move_speech_in)?;
    }
    let mut s = setup();
    let mut services: Vec<Value> = s["services"].as_array().cloned().unwrap_or_default();
    services.retain(|x| x["id"] != json!(id));
    s["services"] = json!(&services);
    let on: Vec<&str> = JOBS.iter().copied().filter(|j| s["jobs"][*j]["service"] == json!(id)).collect();
    if let Some(jobs) = s["jobs"].as_object_mut() {
        jobs.retain(|_, v| v.get("service").and_then(Value::as_str) != Some(id));
    }
    // a job it was chosen for goes off, never by itself to another company
    for j in on {
        if services.iter().any(|x| measured_default(x["preset"].as_str().unwrap_or(""), j).is_some()) {
            pin(&mut s, j);
        }
    }
    delete_key(id);
    save(s)
}

/// What Settings shows: the services (with whether a key is stored, never the key, and whether Test has something to
/// ask) and each job's route.
pub fn summary() -> Value {
    let s = setup();
    let services: Vec<Value> = s["services"]
        .as_array()
        .cloned()
        .unwrap_or_default()
        .into_iter()
        .map(|mut x| {
            let has = x["id"].as_str().and_then(key).is_some();
            x["has_key"] = json!(has);
            x["can_test"] = json!(x["preset"] == json!(crate::housekeeping::VOLC_SPEECH) || check_model(&s, &x).is_some());
            x
        })
        .collect();
    let jobs: serde_json::Map<String, Value> = JOBS
        .iter()
        .map(|j| {
            (
                j.to_string(),
                route(j)
                    .map(|(svc, m)| json!({"service": svc["id"], "model": m}))
                    .unwrap_or(Value::Null),
            )
        })
        .collect();
    json!({"services": services, "routes": jobs, "jobs": s["jobs"], "pinned": s["pinned"]})
}

// ------------------------------------------------------------------ the key store

#[cfg(windows)]
fn target(id: &str) -> Vec<u16> {
    format!("{TARGET}/{id}")
        .encode_utf16()
        .chain(std::iter::once(0))
        .collect()
}

/// A test build never touches the user's store: BLURT_TEST_CLOUD_KEY (as the Mac's BLURT_TEST_COMMANDS builds).
fn test_key() -> Option<String> {
    std::env::var("BLURT_TEST_CLOUD_KEY")
        .ok()
        .filter(|k| !k.is_empty())
}

#[cfg(windows)]
pub fn key(id: &str) -> Option<String> {
    if let Some(k) = test_key() {
        return Some(k);
    }
    use windows::Win32::Security::Credentials::{
        CredFree, CredReadW, CREDENTIALW, CRED_TYPE_GENERIC,
    };
    let t = target(id);
    unsafe {
        let mut p: *mut CREDENTIALW = std::ptr::null_mut();
        CredReadW(
            windows::core::PCWSTR(t.as_ptr()),
            CRED_TYPE_GENERIC,
            None,
            &mut p,
        )
        .ok()?;
        let c = &*p;
        let bytes =
            std::slice::from_raw_parts(c.CredentialBlob, c.CredentialBlobSize as usize).to_vec();
        CredFree(p as *const _);
        String::from_utf8(bytes).ok().filter(|k| !k.is_empty())
    }
}

#[cfg(windows)]
fn store_key(id: &str, k: &str) -> Result<(), String> {
    use windows::Win32::Security::Credentials::{
        CredWriteW, CREDENTIALW, CRED_FLAGS, CRED_PERSIST_LOCAL_MACHINE, CRED_TYPE_GENERIC,
    };
    let mut t = target(id);
    let mut user: Vec<u16> = id.encode_utf16().chain(std::iter::once(0)).collect();
    let mut blob = k.as_bytes().to_vec();
    let c = CREDENTIALW {
        Flags: CRED_FLAGS(0),
        Type: CRED_TYPE_GENERIC,
        TargetName: windows::core::PWSTR(t.as_mut_ptr()),
        CredentialBlobSize: blob.len() as u32,
        CredentialBlob: blob.as_mut_ptr(),
        Persist: CRED_PERSIST_LOCAL_MACHINE,
        UserName: windows::core::PWSTR(user.as_mut_ptr()),
        ..Default::default()
    };
    unsafe { CredWriteW(&c, 0) }.map_err(|e| e.to_string())
}

#[cfg(windows)]
fn delete_key(id: &str) {
    use windows::Win32::Security::Credentials::{CredDeleteW, CRED_TYPE_GENERIC};
    let t = target(id);
    unsafe {
        let _ = CredDeleteW(windows::core::PCWSTR(t.as_ptr()), CRED_TYPE_GENERIC, None);
    }
}

// Linux: the Secret Service (dictation/secret_linux.rs)
#[cfg(target_os = "linux")]
pub fn key(id: &str) -> Option<String> {
    test_key().or_else(|| super::secret_linux::key(id))
}

#[cfg(target_os = "linux")]
fn store_key(id: &str, k: &str) -> Result<(), String> {
    super::secret_linux::store_key(id, k)
}

#[cfg(target_os = "linux")]
fn delete_key(id: &str) {
    super::secret_linux::delete_key(id)
}

#[cfg(not(any(windows, target_os = "linux")))]
pub fn key(_id: &str) -> Option<String> {
    test_key()
}

#[cfg(not(any(windows, target_os = "linux")))]
fn store_key(_id: &str, _k: &str) -> Result<(), String> {
    Err("no key store on this system yet".into())
}

#[cfg(not(any(windows, target_os = "linux")))]
fn delete_key(_id: &str) {}

#[cfg(test)]
mod tests {
    use serde_json::json;

    #[test]
    fn one_save_puts_each_checked_job_once() {
        let v = |xs: &[&str]| xs.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        assert_eq!(super::job_list(Some("vision"), None).unwrap(), v(&["vision"]));
        // the boxes win over the single job, in their order, each once
        assert_eq!(super::job_list(Some("vision"), Some(&v(&["polish", "translate", "polish"]))).unwrap(), v(&["polish", "translate"]));
        assert!(super::job_list(None, Some(&v(&["polish", "speech"]))).is_err());
        assert!(super::job_list(None, Some(&[])).is_err());
        assert!(super::job_list(None, None).is_err());
    }

    #[test]
    fn the_presets_addresses_by_region() {
        let mm = super::preset("minimax").unwrap();
        assert!(mm.regional() && !mm.custom());
        assert_eq!(mm.base(Some("china")), Some("https://api.minimax.cn/v1"));
        assert_eq!(mm.base(Some("global")), Some("https://api.minimax.io/v1"));
        // a service saved without a region: the first address (Model Studio's Beijing one, as before regions)
        assert_eq!(super::preset("dashscope").unwrap().base(None), Some("https://dashscope.aliyuncs.com/compatible-mode/v1"));
        assert_eq!(super::preset("deepseek").unwrap().base(Some("global")), Some("https://api.deepseek.com"));
        assert!(super::preset("custom-openai").unwrap().custom());
        assert_eq!(super::preset("custom-anthropic").unwrap().base(None), None);
        assert_eq!(super::preset("anthropic").unwrap().protocol, "anthropic");
        assert!(super::preset("volcengine-speech").is_none());
    }

    #[test]
    fn a_service_is_sent_to_its_address_in_its_protocol() {
        let c = super::request(
            &json!({"id": "custom-1", "preset": "custom-anthropic", "base_url": " https://api.minimax.io/anthropic "}),
            "MiniMax-M3",
            "sk-cp-x",
        );
        assert_eq!(c["protocol"], "anthropic");
        assert_eq!(c["base_url"], "https://api.minimax.io/anthropic");
        assert_eq!(c["model"], "MiniMax-M3");
        assert_eq!(c["service"], "custom-1");
        let c = super::request(&json!({"id": "custom-2", "preset": "custom-openai", "base_url": "https://opencode.ai/zen/go/v1"}), "m", "k");
        assert_eq!((c["protocol"].as_str(), c["base_url"].as_str()), (Some("openai"), Some("https://opencode.ai/zen/go/v1")));
        let c = super::request(&json!({"id": "minimax", "preset": "minimax", "region": "global"}), "MiniMax-M3", "k");
        assert_eq!((c["protocol"].as_str(), c["base_url"].as_str()), (Some("openai"), Some("https://api.minimax.io/v1")));
        let c = super::request(&json!({"id": "moonshot", "preset": "moonshot", "region": "china"}), "kimi", "k");
        assert_eq!(c["base_url"], "https://api.moonshot.cn/v1");
        let c = super::request(&json!({"id": "anthropic", "preset": "anthropic"}), "claude", "k");
        assert_eq!((c["protocol"].as_str(), c["base_url"].as_str()), (Some("anthropic"), Some("https://api.anthropic.com")));
        // a preset this build doesn't know: OpenAI-compatible, at its own address
        let c = super::request(&json!({"id": "x", "preset": "future", "base_url": "https://x.example/v1"}), "m", "k");
        assert_eq!((c["protocol"].as_str(), c["base_url"].as_str()), (Some("openai"), Some("https://x.example/v1")));
    }

    #[test]
    fn a_new_services_id() {
        let taken = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert_eq!(super::new_id("minimax", &taken(&["deepseek"])), "minimax");
        assert_eq!(super::new_id("minimax", &taken(&["minimax"])), "minimax-2");
        assert_eq!(super::new_id("custom-openai", &taken(&[])), "custom-1");
        assert_eq!(super::new_id("custom-anthropic", &taken(&["custom-1", "custom-2"])), "custom-3");
    }

    #[test]
    fn what_keeps_a_custom_model_from_testing() {
        let p = super::custom_problem;
        assert_eq!(p("https://api.minimax.io/v1", "MiniMax-M3", "sk-cp-abc", false), None);
        assert_eq!(p("http://localhost:11434/v1", "qwen3:8b", "", true), None);
        assert_eq!(p("http://api.example.com/v1", "m", "k", false), Some("address"));
        // a server on this computer asks for no key
        assert_eq!(super::typed_key(" ", "http://localhost:11434/v1"), "none");
        assert_eq!(super::typed_key(" sk-1 ", "http://127.0.0.1:1234/v1"), "sk-1");
        assert_eq!(super::typed_key("", "https://api.moonshot.cn/v1"), "");
        assert!(!super::on_this_computer("https://localhost.example.com/v1"));
        assert_eq!(p("api.example.com/v1", "m", "k", false), Some("address"));
        assert_eq!(p("https://openrouter.ai/api/v1", "openai/gpt-6-mini", "k", false), None);
        assert_eq!(p("https://x.example/v1", "", "k", false), Some("model_id"));
        assert_eq!(p("https://x.example/v1", "a model", "k", false), Some("model_id"));
        assert_eq!(p("https://x.example/v1", "m", "  ", false), Some("no_key"));
        assert_eq!(p("https://x.example/v1", "m", "sk-a b", false), Some("key_spaces"));
        assert_eq!(p("https://x.example/v1", "m", "sk-\u{e7}", false), Some("key_characters"));
    }

    #[test]
    fn a_voice_edits_service() {
        let s = |jobs: serde_json::Value| {
            json!({"v": 2, "jobs": jobs, "services": [
                {"id": "custom-1", "preset": "custom-openai", "base_url": "https://x.example/v1"},
                {"id": "dashscope", "preset": "dashscope"}, {"id": "deepseek", "preset": "deepseek"}]})
        };
        let pick = |jobs, keys: &'static [&str]| {
            super::edit_route_in(&s(jobs), &|id| keys.contains(&id)).map(|(svc, m)| format!("{}:{m}", svc["id"].as_str().unwrap()))
        };
        let all: &[&str] = &["custom-1", "dashscope", "deepseek"];
        // polish's, wherever the user put it
        assert_eq!(pick(json!({"polish": {"service": "custom-1", "model": "m"}}), all).as_deref(), Some("custom-1:m"));
        // polish on this computer: translate's, then the one Auto would take
        assert_eq!(pick(json!({"polish": "local", "translate": {"service": "deepseek"}}), all).as_deref(), Some("deepseek:deepseek-flash"));
        assert_eq!(pick(json!({"polish": "local", "translate": "local"}), all).as_deref(), Some("dashscope:deepseek-v4.1-flash"));
        assert_eq!(pick(json!({}), &["deepseek"]).as_deref(), Some("deepseek:deepseek-flash"));
        // polish's service lost its key
        assert_eq!(pick(json!({"polish": {"service": "custom-1", "model": "m"}}), &["deepseek"]).as_deref(), Some("deepseek:deepseek-flash"));
        assert_eq!(pick(json!({}), &[]), None);
        assert!(super::edit_route_in(&json!({"v": 2}), &|_| true).is_none());
        // Auto itself is what it was
        assert_eq!(super::route_in(&s(json!({})), "polish", &|_| true).unwrap().0["id"], "dashscope");
        assert!(super::route_in(&s(json!({"polish": "local"})), "polish", &|_| true).is_none());
    }

    /// the file's services and jobs, as a user of three services has them
    fn three() -> serde_json::Value {
        json!({"v": 2, "services": [
            {"id": "custom-1", "preset": "custom-openai", "base_url": "https://x.example/v1", "name": "Mine"},
            {"id": "dashscope", "preset": "dashscope"}, {"id": "deepseek", "preset": "deepseek"}],
            "jobs": {"polish": {"service": "dashscope", "model": "deepseek-v4.1-flash"}, "vision": {"service": "custom-1", "model": "see-1"}}})
    }

    /// save_edit on that file: (the answer, the file after, the keys stored)
    fn edit(i: usize, new: serde_json::Value, secret: Option<&str>, works: Option<serde_json::Value>) -> (serde_json::Value, serde_json::Value, Vec<String>) {
        let mut file = three();
        let mut keys = vec![];
        let old = file["services"][i].clone();
        let out = super::save_edit(&old, new, secret, || Ok(works.clone()), |svc, k| {
            file = super::with_service(file.clone(), svc);
            keys.extend(k.map(String::from));
            Ok(())
        })
        .unwrap();
        (out, file, keys)
    }

    #[test]
    fn an_edit_keeps_the_services_id_place_and_jobs() {
        let f = three();
        let new = super::edited(&f["services"][1], Some("global"), Some("https://dashscope-intl.aliyuncs.com/compatible-mode/v1"), Some("no name here"));
        assert_eq!(new, json!({"id": "dashscope", "preset": "dashscope", "region": "global"}));
        // a region alone: asked with the saved key; one that doesn't work there saves nothing, else no key is written
        assert_eq!(edit(1, new.clone(), None, Some(json!({"ok": false, "code": "auth"}))).1, three());
        let (out, after, keys) = edit(1, new.clone(), None, Some(json!({"ok": true, "ms": 9})));
        assert_eq!(out, json!({"ok": true, "ms": 9}));
        assert_eq!(after["services"][1], new);
        assert_eq!((&after["services"][0], &after["services"][2]), (&f["services"][0], &f["services"][2]));
        assert_eq!(after["jobs"], f["jobs"]);
        assert!(keys.is_empty());
        // Automatic still takes the first of them
        assert_eq!(super::auto_in(&after, "translate", &|_| true).unwrap().0["id"], "dashscope");
        // the user's own: its address and name; an emptied name is none
        let own = super::edited(&f["services"][0], None, Some(" https://y.example/v1 "), Some(" "));
        assert_eq!(own, json!({"id": "custom-1", "preset": "custom-openai", "base_url": "https://y.example/v1"}));
        // what else the file holds for it stays
        assert_eq!(super::edited(&json!({"id": "x", "preset": "deepseek", "later": 1}), None, Some("https://api.deepseek.com"), None)["later"], 1);
    }

    #[test]
    fn a_new_key_replaces_the_old_one_only_when_it_works() {
        let same = three()["services"][1].clone();
        let (out, after, keys) = edit(1, same.clone(), Some("sk-bad"), Some(json!({"ok": false, "code": "auth", "error": "Incorrect API key provided: sk-bad"})));
        assert_eq!(out, json!({"ok": false, "code": "auth"}), "the service's own words stay here: they can repeat the key");
        assert_eq!(after, three());
        assert!(keys.is_empty());
        // a good key on an account with nothing left (HTTP 402): said as that, and not saved either
        let (out, after, keys) = edit(1, same.clone(), Some("sk-empty"), Some(json!({"ok": false, "code": "balance", "error": "HTTP 402"})));
        assert_eq!((out, after, keys), (json!({"ok": false, "code": "balance"}), three(), vec![]));
        // also with a new address: neither is saved
        let moved = super::edited(&same, None, Some("https://proxy.example/v1"), None);
        assert_eq!(edit(1, moved, Some("sk-bad"), Some(json!({"ok": false, "code": "network"}))).1, three());
        let (out, after, keys) = edit(1, same.clone(), Some("sk-good"), Some(json!({"ok": true, "ms": 320, "model": "m"})));
        assert_eq!(out, json!({"ok": true, "ms": 320}));
        assert_eq!((after, keys), (three(), vec!["sk-good".to_string()]));
        // no model to ask: kept as typed
        assert_eq!(edit(1, same, Some("sk-new"), None).2, ["sk-new"]);
    }

    #[test]
    fn nothing_typed_and_nothing_changed_writes_nothing() {
        let mut asked = 0;
        let s = three()["services"][2].clone();
        let out = super::save_edit(&s, super::edited(&s, None, Some("https://api.deepseek.com"), None), None, || {
            asked += 1;
            Ok(None)
        }, |_, _| panic!("written")).unwrap();
        assert_eq!((out, asked), (json!({"ok": true}), 0));
        assert_eq!(super::key_problem("", true), None);
        assert_eq!(super::key_problem(" ", false), Some("no_key"));
        assert_eq!(super::key_problem("sk a", true), Some("key_spaces"));
    }

    #[test]
    fn what_a_services_test_asks() {
        let f = three();
        let m = |i: usize| super::check_model(&f, &f["services"][i]);
        assert_eq!(m(1).as_deref(), Some("deepseek-v4.1-flash"));
        assert_eq!(m(0).as_deref(), Some("see-1"), "the model a job uses there");
        assert_eq!(super::check_model(&f, &json!({"id": "openai", "preset": "openai"})), None);
    }

    #[test]
    fn the_speech_server_gets_the_other_regions_address() {
        assert_eq!(super::other_address(&json!({"preset": "dashscope"})), None);
        assert_eq!(super::other_address(&json!({"preset": "dashscope", "region": "china"})), None);
        assert_eq!(super::other_address(&json!({"preset": "dashscope", "region": "global"})).as_deref(), Some("https://dashscope-intl.aliyuncs.com/compatible-mode/v1"));
        assert_eq!(super::other_address(&json!({"preset": "openai", "base_url": "https://p.example/v1"})).as_deref(), Some("https://p.example/v1"));
    }

    /// Both Add sheets (a cloud model, cloud recognition) connect with `added`: the key is tried, and then used by the
    /// text jobs and the speech server, at the region picked.
    #[test]
    fn an_international_key_goes_to_the_international_address() {
        let intl = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1";
        let svc = super::added("dashscope", Some("global"), None);
        assert_eq!(svc, json!({"id": "dashscope", "preset": "dashscope", "region": "global"}));
        let tried = super::request(&svc, &super::check_model(&json!({}), &svc).unwrap(), "sk-x");
        assert_eq!((&tried["base_url"], &tried["key"]), (&json!(intl), &json!("sk-x")));
        assert_eq!(super::other_address(&svc).as_deref(), Some(intl));
        let here = super::added("dashscope", Some("china"), None);
        assert_eq!(super::request(&here, "m", "k")["base_url"], json!("https://dashscope.aliyuncs.com/compatible-mode/v1"));
        assert_eq!(super::other_address(&here), None);
        // a service with one address has no region to keep
        assert_eq!(super::added("deepseek", Some("global"), None), json!({"id": "deepseek", "preset": "deepseek"}));
    }

    /// A recording and a key stay with one company: OpenAI removed, or added beside a key in the environment.
    #[test]
    fn the_speech_jobs_stay_with_their_company() {
        use super::{move_speech_in, old_openai, same_service, taken_ids};
        let home = "https://api.openai.com/v1";
        assert!(same_service(home, "https://API.openai.com:443/v1/"));
        for other in ["https://api.openai.com.evil.example/v1", "http://api.openai.com/v1", "https://api.groq.com/openai/v1", ""] {
            assert!(!same_service(home, other), "{other}");
        }
        let openai = json!({"id": "openai", "preset": "openai"});
        let on = |asr: serde_json::Value| json!({"asr": asr, "record": {"cloud": {"services": [openai]}, "dictation": {"asr_model": "openai-compatible", "key": "f9"}}});
        // 1.5.2: the connected OpenAI's key did the jobs; they name it now, and every other job stays
        let mut cfg = on(json!({"models": {"note": "openai-compatible", "batch": "sensevoice-small"}}));
        move_speech_in(&mut cfg);
        assert_eq!(cfg["record"]["dictation"], json!({"asr_model": "cloud:openai:gpt-transcribe", "key": "f9"}));
        assert_eq!(cfg["asr"]["models"], json!({"note": "cloud:openai:gpt-transcribe", "batch": "sensevoice-small"}));
        assert_eq!(cfg["record"]["cloud"]["services"][0]["models"], json!({"speech": ["gpt-transcribe"]}));
        assert!(old_openai(&cfg).is_none());
        // set by hand for every job: they follow too, with its model
        let mut hand = json!({"asr": {"backend": "openai", "model": "whisper-1"}, "record": {"cloud": {"services": [{"id": "openai", "preset": "openai"}]}}});
        move_speech_in(&mut hand);
        assert_eq!(hand["asr"]["models"], json!({"batch": "cloud:openai:whisper-1", "live": "cloud:openai:whisper-1", "note": "cloud:openai:whisper-1"}));
        assert!(old_openai(&hand).is_none());
        // settled: the environment's key, chosen afterwards, is not OpenAI's
        cfg["record"]["dictation"]["asr_model"] = json!("openai-compatible");
        let chosen = cfg.clone();
        move_speech_in(&mut cfg);
        assert_eq!(cfg, chosen);
        // OpenAI connected later: the jobs are on the environment's key, and stay there
        let mut later = on(json!({"cloud": {"moved": true}}));
        let before = later.clone();
        move_speech_in(&mut later);
        assert_eq!(later, before);
        // a removed service's id isn't given to the next one while a speech job names it
        let gone = json!({"asr": {"models": {"note": "cloud:custom-1:a:b"}}, "record": {"cloud": {"services": [openai]}, "dictation": {"asr_model": "cloud:custom-2:m"}}});
        assert_eq!(super::new_id("custom-openai", &taken_ids(&gone)), "custom-3");
        // a saved key goes to its service's other region, never to an address typed over it
        let ds = json!({"id": "dashscope", "preset": "dashscope", "region": "china"});
        assert!(super::key_fits(&ds, &super::edited(&ds, Some("global"), None, None)));
        assert!(super::key_fits(&openai, &super::edited(&openai, None, Some("https://api.openai.com/v1/"), None)));
        assert!(!super::key_fits(&openai, &super::edited(&openai, None, Some("https://relay.example/v1"), None)));
    }

    #[test]
    fn a_services_speech_models() {
        use super::*;
        let mut own = json!({"id": "custom-1", "preset": "custom-openai", "base_url": "https://a.example/v1"});
        assert!(speech_models(&own).is_empty());
        for m in ["a", "b", "a", "c", "d", "e", "f", " "] {
            add_model(&mut own, "speech", m);
        }
        assert_eq!(speech_models(&own), ["a", "c", "d", "e", "f"]);
        assert_eq!(speech_models(&json!({"id": "groq", "preset": "groq", "models": {"speech": ["whisper-large-v3"]}})), ["whisper-large-v3-turbo", "whisper-large-v3"]);
        assert!(speech_models(&json!({"id": "openai", "preset": "openai", "base_url": "https://relay.example/v1"})).is_empty());
        assert!(cloud_recognizer(&speech_model_id("custom-1", "org/asr:v2")) && cloud_recognizer("qwen3-asr-flash") && !cloud_recognizer("sensevoice-small"));
        assert!(by_service("groq") && !by_service("dashscope") && !by_service("custom-anthropic"));
    }

    #[test]
    fn a_key_added_for_one_job_moves_no_other() {
        use super::pin_others;
        let s = |jobs: serde_json::Value, ids: &[&str]| json!({"v": 2, "services": ids.iter().map(|i| json!({"id": i, "preset": i})).collect::<Vec<_>>(), "jobs": jobs});
        let ds = json!({"id": "dashscope", "preset": "dashscope"});
        // for speech: polish, translate and pictures stay on this computer
        assert_eq!(pin_others(&s(json!({}), &[]), &ds, None, &|_| true)["jobs"], json!({"polish": "local", "translate": "local", "vision": "local"}));
        // for polish: polish moves, and translation, which follows it
        assert_eq!(pin_others(&s(json!({}), &[]), &ds, Some("polish"), &|_| true)["jobs"], json!({"vision": "local"}));
        // DeepSeek has polish and translate already and keeps them, by name: also once DeepSeek is gone
        let deep = json!({"service": "deepseek", "model": "deepseek-flash"});
        assert_eq!(pin_others(&s(json!({}), &["deepseek"]), &ds, None, &|_| true)["jobs"], json!({"polish": deep, "translate": deep, "vision": "local"}));
        // listed first with its key gone, then given one for speech: the same
        assert_eq!(pin_others(&s(json!({}), &["dashscope", "deepseek"]), &ds, None, &|_| true)["jobs"]["polish"], deep);
        // a job someone chose stays
        assert_eq!(pin_others(&s(json!({"polish": deep}), &[]), &ds, None, &|_| true)["jobs"]["polish"], deep);
        // kept off by Blurt: a service added for everything takes them up, one added for another job doesn't
        let mut cfg = json!({"record": {"cloud": pin_others(&s(json!({}), &[]), &ds, None, &|_| true)}});
        cfg["record"]["cloud"]["services"] = json!([ds]);
        let deepseek = json!({"id": "deepseek", "preset": "deepseek"});
        let add = |row: Option<&'static str>| super::Adding { svc: deepseek.clone(), new: true, fresh: Some("k"), row, jobs: &[], model: "", speech_model: None };
        let mut other = cfg.clone();
        super::add_in(&mut other, &add(Some("note")), &|_| true);
        assert_eq!(other["record"]["cloud"]["jobs"], cfg["record"]["cloud"]["jobs"]);
        super::add_in(&mut cfg, &add(None), &|_| true);
        let to = json!({"service": "deepseek", "model": "deepseek-flash"});
        assert_eq!(cfg["record"]["cloud"]["jobs"], json!({"polish": to, "translate": to, "vision": "local"}));
        assert_eq!(cfg["record"]["cloud"]["pinned"], json!(["vision"]));
        // what was saved while the window tested stays
        assert_eq!(cfg["record"]["cloud"]["services"].as_array().unwrap().len(), 2);
        // a service Auto never picks moves nothing
        assert_eq!(pin_others(&s(json!({}), &[]), &json!({"id": "groq", "preset": "groq"}), None, &|_| true)["jobs"], json!({}));
    }

    #[test]
    fn the_volcengine_pair() {
        assert_eq!(super::volc_split(" 123:abc:def "), Some(("123".into(), "abc:def".into())));
        assert_eq!(super::volc_split("nopair"), None);
        assert_eq!(super::volc_split(":x"), None);
    }
}
