//! The computer as a take found it (the Mac's BlurtCore `DictationMachine`): what the timings alone can't explain
//! afterwards. Numbers only, kept on the take's history line as `machine`, under the Mac's names where they mean the
//! same here:
//!   memory       the share of memory still free for programs (0–100)
//!   swap_mb      swap in use (Linux)
//!   load         how busy the processors are, 1 = all of them: Linux's 1-minute load average over the cores; Windows
//!                keeps none, so the busy share of the last minute or two (`Busy`)
//!   low_power    Windows' battery saver
//!   idle_s       seconds since the last take
//!   asr_warm     the speech server was up at the key-down; polish_warm the polish server
//! The Mac's `pressure` and `thermal` have no counterpart here.

use std::time::{Duration, Instant};

use serde_json::{json, Value};

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Machine {
    pub memory: Option<u64>,
    pub swap_mb: Option<u64>,
    pub load: Option<f64>,
    pub low_power: Option<bool>,
    pub idle_s: Option<u64>,
    pub asr_warm: Option<bool>,
    pub polish_warm: Option<bool>,
}

impl Machine {
    /// Only what is known; null when nothing is.
    pub fn json(&self) -> Value {
        let mut o = serde_json::Map::new();
        let mut put = |k: &str, v: Option<Value>| {
            if let Some(v) = v {
                o.insert(k.into(), v);
            }
        };
        put("memory", self.memory.map(|v| json!(v)));
        put("swap_mb", self.swap_mb.map(|v| json!(v)));
        put("load", self.load.map(|v| json!((v * 100.0).round() / 100.0)));
        put("low_power", self.low_power.map(|v| json!(v)));
        put("idle_s", self.idle_s.map(|v| json!(v)));
        put("asr_warm", self.asr_warm.map(|v| json!(v)));
        put("polish_warm", self.polish_warm.map(|v| json!(v)));
        if o.is_empty() {
            Value::Null
        } else {
            Value::Object(o)
        }
    }

    /// The system's part, read now (two or three calls).
    #[cfg(windows)]
    pub fn now(busy: &mut Busy) -> Machine {
        use windows::Win32::System::Power::{GetSystemPowerStatus, SYSTEM_POWER_STATUS};
        use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
        let mut m = MEMORYSTATUSEX { dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
        let mut p = SYSTEM_POWER_STATUS::default();
        let (mem, pow) = unsafe { (GlobalMemoryStatusEx(&mut m).is_ok(), GetSystemPowerStatus(&mut p).is_ok()) };
        Machine {
            memory: mem.then(|| 100u64.saturating_sub(m.dwMemoryLoad as u64)),
            load: busy.share(cpu_times()),
            low_power: pow.then_some(p.SystemStatusFlag == 1),
            ..Machine::default()
        }
    }

    #[cfg(target_os = "linux")]
    pub fn now(_busy: &mut Busy) -> Machine {
        let read = |p: &str| std::fs::read_to_string(p).unwrap_or_default();
        let (memory, swap_mb) = meminfo(&read("/proc/meminfo"));
        let cores = std::thread::available_parallelism().map_or(1, |n| n.get());
        Machine { memory, swap_mb, load: loadavg(&read("/proc/loadavg"), cores), ..Machine::default() }
    }
}

/// /proc/meminfo → (available memory in percent, swap in use in MB).
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn meminfo(s: &str) -> (Option<u64>, Option<u64>) {
    let kb = |k: &str| s.lines().find_map(|l| l.strip_prefix(k)?.strip_prefix(':')?.split_whitespace().next()?.parse::<u64>().ok());
    let memory = kb("MemTotal").filter(|t| *t > 0).zip(kb("MemAvailable")).map(|(t, a)| a.min(t) * 100 / t);
    (memory, kb("SwapTotal").zip(kb("SwapFree")).map(|(t, f)| t.saturating_sub(f) / 1024))
}

/// /proc/loadavg → the last minute's, over the cores.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn loadavg(s: &str, cores: usize) -> Option<f64> {
    Some(s.split_whitespace().next()?.parse::<f64>().ok()? / cores.max(1) as f64)
}

/// How busy the processors were lately, from their running totals: read once a minute (`sample`), asked at a key-down
/// for the share since the reading before the last — never the few milliseconds since the last one.
#[derive(Default)]
pub struct Busy {
    /// (when, idle time, all time), the older one first
    was: Option<(u64, u64)>,
    last: Option<(Instant, (u64, u64))>,
}

impl Busy {
    const EVERY: Duration = Duration::from_secs(60);

    /// Called often; reads only once a minute. Windows only: Linux keeps its own average.
    pub fn sample(&mut self) {
        if cfg!(windows) && self.last.is_none_or(|(at, _)| at.elapsed() >= Self::EVERY) {
            if let Some(t) = cpu_times() {
                self.add(t);
            }
        }
    }

    fn add(&mut self, t: (u64, u64)) {
        self.was = self.last.map(|(_, l)| l);
        self.last = Some((Instant::now(), t));
    }

    /// 0…1; None before there is anything to compare with.
    #[cfg_attr(not(windows), allow(dead_code))]
    fn share(&self, now: Option<(u64, u64)>) -> Option<f64> {
        let ((idle, all), (idle0, all0)) = (now?, self.was.or(self.last.map(|(_, l)| l))?);
        let d = all.checked_sub(all0).filter(|d| *d > 0)?;
        Some(1.0 - (idle.saturating_sub(idle0) as f64 / d as f64).min(1.0))
    }
}

/// (idle, all) processor time since the start, in the system's units.
#[cfg(windows)]
fn cpu_times() -> Option<(u64, u64)> {
    use windows::Win32::Foundation::FILETIME;
    use windows::Win32::System::Threading::GetSystemTimes;
    let (mut idle, mut kernel, mut user) = (FILETIME::default(), FILETIME::default(), FILETIME::default());
    unsafe { GetSystemTimes(Some(&mut idle), Some(&mut kernel), Some(&mut user)) }.ok()?;
    let t = |f: FILETIME| (u64::from(f.dwHighDateTime) << 32) | u64::from(f.dwLowDateTime);
    // the kernel's time has the idle time in it
    Some((t(idle), t(kernel) + t(user)))
}

#[cfg(not(windows))]
fn cpu_times() -> Option<(u64, u64)> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn linux_says_it_in_proc() {
        let s = "MemTotal:       32654180 kB\nMemFree:         1200000 kB\nMemAvailable:   16327090 kB\nSwapTotal:       8388604 kB\nSwapFree:        7340028 kB\n";
        assert_eq!(meminfo(s), (Some(50), Some(1024)));
        assert_eq!(meminfo(""), (None, None));
        assert_eq!(loadavg("4.00 3.20 2.90 2/1234 5678\n", 16), Some(0.25));
        assert_eq!(loadavg("", 16), None);
    }

    #[test]
    fn the_busy_share_is_over_the_last_minutes() {
        let mut b = Busy::default();
        assert_eq!(b.share(Some((0, 0))), None);
        b.add((100, 200));
        assert_eq!(b.share(Some((150, 300))), Some(0.5));
        b.add((150, 300)); // the older reading counts, not the one just made
        assert_eq!(b.share(Some((160, 340))), Some(1.0 - 60.0 / 140.0));
        assert_eq!(b.share(Some((150, 300))), Some(0.5));
        assert_eq!(b.share(None), None);
    }

    #[test]
    fn only_what_is_known_is_kept() {
        let m = Machine { memory: Some(41), load: Some(0.456), idle_s: Some(900), asr_warm: Some(false), ..Machine::default() };
        assert_eq!(m.json(), json!({"memory": 41, "load": 0.46, "idle_s": 900, "asr_warm": false}));
        assert_eq!(Machine::default().json(), Value::Null);
    }
}
