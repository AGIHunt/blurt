//! A take's recording (docs/design/dictation.md §An hour): on the disk while it is being said, and only its last minutes
//! in memory. Nothing here is the system's: tests below, on any machine.

use std::path::{Path, PathBuf};
use std::sync::mpsc::Sender;

use serde_json::{json, Value};

const SR: u32 = 16_000;

/// A take's samples by their place in the take, the last `KEPT` seconds of them in memory: an hour is 230 MB as floats,
/// and once a piece and its window went to the recogniser nothing asks for it again (the whole take is the file's).
#[derive(Default)]
pub struct TakeAudio {
    gone: usize,
    x: Vec<f32>,
}

/// Longer than the pieces not cut yet and the open window together (segmenter.rs, rehear.rs: up to 20 s each).
const KEPT: usize = 120 * SR as usize;

impl TakeAudio {
    /// How long the take is, what left memory included.
    pub fn len(&self) -> usize {
        self.gone + self.x.len()
    }

    pub fn add(&mut self, samples: &[f32]) {
        self.x.extend_from_slice(samples);
    }

    /// The samples from `s` to `e` of the take, as far as they are there.
    pub fn part(&self, s: usize, e: usize) -> &[f32] {
        let at = |i: usize| i.saturating_sub(self.gone).min(self.x.len());
        &self.x[at(s)..at(e).max(at(s))]
    }

    /// What is in memory: all of it, until `forget`.
    pub fn held(&self) -> &[f32] {
        &self.x
    }

    /// What is older than `KEPT` goes (twice that is held before anything moves, so it costs nothing).
    pub fn forget(&mut self) {
        if self.x.len() >= 2 * KEPT {
            let n = self.x.len() - KEPT;
            self.x.drain(..n);
            self.gone += n;
        }
    }
}

/// The header of a 16-bit mono 16 kHz WAV with `n` samples.
fn wav_header(n: u32) -> [u8; 44] {
    let mut h = [0u8; 44];
    h[0..4].copy_from_slice(b"RIFF");
    h[4..8].copy_from_slice(&(36 + n * 2).to_le_bytes());
    h[8..16].copy_from_slice(b"WAVEfmt ");
    h[16..20].copy_from_slice(&16u32.to_le_bytes());
    h[20..22].copy_from_slice(&1u16.to_le_bytes());
    h[22..24].copy_from_slice(&1u16.to_le_bytes());
    h[24..28].copy_from_slice(&SR.to_le_bytes());
    h[28..32].copy_from_slice(&(SR * 2).to_le_bytes());
    h[32..34].copy_from_slice(&2u16.to_le_bytes());
    h[34..36].copy_from_slice(&16u16.to_le_bytes());
    h[36..40].copy_from_slice(b"data");
    h[40..44].copy_from_slice(&(n * 2).to_le_bytes());
    h
}

fn pcm16(samples: &[f32]) -> Vec<u8> {
    samples.iter().flat_map(|s| ((s.clamp(-1.0, 1.0) * 32767.0) as i16).to_le_bytes()).collect()
}

/// 16-bit mono 16 kHz WAV.
pub fn write_wav(path: &std::path::Path, samples: &[f32]) -> std::io::Result<()> {
    use std::io::Write;
    let mut f = std::fs::File::create(path)?;
    f.write_all(&wav_header(samples.len() as u32))?;
    f.write_all(&pcm16(samples))
}

/// A take's recording, on the disk while it is being said (the Mac's NoteVoice): a crash or a power cut costs the last
/// second, not the take. The file is a whole WAV after every write (its header's length goes up with it). The disk is
/// written by a thread of its own, so a slow one never holds up the microphone.
pub struct WavFile {
    tx: Option<Sender<Vec<f32>>>,
    thread: Option<std::thread::JoinHandle<std::io::Result<usize>>>,
    path: std::path::PathBuf,
}

/// Samples gathered before they are written: one second.
const WRITE_EVERY: usize = SR as usize;

impl WavFile {
    pub fn create(path: &std::path::Path) -> std::io::Result<WavFile> {
        use std::io::{Seek, SeekFrom, Write};
        let mut f = std::fs::File::create(path)?;
        f.write_all(&wav_header(0))?;
        let (tx, rx) = std::sync::mpsc::channel::<Vec<f32>>();
        let thread = std::thread::spawn(move || {
            let mut held: Vec<f32> = vec![];
            let mut written = 0usize;
            let mut put = |held: &mut Vec<f32>| -> std::io::Result<usize> {
                f.write_all(&pcm16(held))?;
                written += held.len();
                held.clear();
                f.seek(SeekFrom::Start(0))?;
                f.write_all(&wav_header(written as u32))?;
                f.seek(SeekFrom::End(0))?;
                Ok(written)
            };
            while let Ok(x) = rx.recv() {
                held.extend_from_slice(&x);
                if held.len() >= WRITE_EVERY {
                    put(&mut held)?;
                }
            }
            put(&mut held)
        });
        Ok(WavFile { tx: Some(tx), thread: Some(thread), path: path.to_path_buf() })
    }

    pub fn append(&self, samples: &[f32]) {
        if let Some(tx) = &self.tx {
            let _ = tx.send(samples.to_vec());
        }
    }

    /// Everything on the disk and the file closed; how many samples are in it. Err: the disk refused some of it.
    pub fn finish(mut self) -> std::io::Result<usize> {
        self.close()
    }

    /// The take isn't kept: its file goes.
    pub fn discard(mut self) {
        let _ = self.close();
        let _ = std::fs::remove_file(&self.path);
    }

    fn close(&mut self) -> std::io::Result<usize> {
        self.tx = None;
        match self.thread.take() {
            Some(t) => t.join().unwrap_or_else(|_| Err(std::io::Error::other("the recording's writer stopped"))),
            None => Ok(0),
        }
    }
}

/// A spoken note's recording (voice.rs, snap_voice.rs): its file waits in a folder of its own while the note is being said
/// and recognised, beside a line that says whose it is, then moves to where the note is kept. Dropped without `keep`, both
/// go; left behind by a crash, the next launch finds them (`cut_off`).
pub struct NoteAudio {
    mem: TakeAudio,
    file: Option<WavFile>,
    wav: PathBuf,
    about: PathBuf,
    /// the move failed: the files stay for the next launch
    leave: bool,
}

impl NoteAudio {
    pub fn start(dir: &Path, tag: &str, about: &Value) -> NoteAudio {
        let (wav, line) = (dir.join(format!("{tag}.wav")), dir.join(format!("{tag}.json")));
        let ready = std::fs::create_dir_all(dir).and_then(|()| std::fs::write(&line, about.to_string()));
        let file = ready.and_then(|()| WavFile::create(&wav)).ok();
        NoteAudio { mem: TakeAudio::default(), file, wav, about: line, leave: false }
    }

    pub fn add(&mut self, samples: &[f32]) {
        self.mem.add(samples);
        if let Some(f) = &self.file {
            f.append(samples);
            self.mem.forget();
        }
    }

    pub fn len(&self) -> usize {
        self.mem.len()
    }

    pub fn part(&self, s: usize, e: usize) -> &[f32] {
        self.mem.part(s, e)
    }

    /// The whole recording as a closed file (nothing is added after this).
    pub fn whole(&mut self) -> std::io::Result<&Path> {
        if let Some(f) = self.file.take() {
            if !f.finish().is_ok_and(|n| n == self.mem.len()) {
                write_wav(&self.wav, self.mem.held())?;
            }
        } else if !self.wav.is_file() {
            write_wav(&self.wav, self.mem.held())?;
        }
        Ok(&self.wav)
    }

    /// The recording goes to `to`.
    pub fn keep(mut self, to: &Path) -> std::io::Result<()> {
        let r = self.whole().map(Path::to_path_buf).and_then(|wav| move_file(&wav, to));
        self.leave = r.is_err();
        r
    }
}

impl Drop for NoteAudio {
    fn drop(&mut self) {
        if self.leave || std::thread::panicking() {
            return;
        }
        if let Some(f) = self.file.take() {
            let _ = f.finish();
        }
        let _ = std::fs::remove_file(&self.wav);
        let _ = std::fs::remove_file(&self.about);
    }
}

/// Renamed, or copied where the folder is on another disk.
pub fn move_file(from: &Path, to: &Path) -> std::io::Result<()> {
    if let Some(d) = to.parent() {
        std::fs::create_dir_all(d)?;
    }
    std::fs::rename(from, to).or_else(|_| std::fs::copy(from, to).and_then(|_| std::fs::remove_file(from)))
}

/// A note a crash cut off.
#[derive(Debug)]
pub struct CutOff {
    pub wav: PathBuf,
    /// what `NoteAudio::start` was told
    pub about: Value,
    pub seconds: f64,
    /// when its last second was written
    pub ended: std::time::SystemTime,
}

/// The notes in `dir` begun before `launched`, oldest first; those under a second long are removed.
pub fn cut_off(dir: &Path, launched: std::time::SystemTime) -> Vec<CutOff> {
    let mut out: Vec<CutOff> = vec![];
    for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let line = e.path();
        if line.extension().is_none_or(|x| x != "json") || e.metadata().and_then(|m| m.modified()).map_or(true, |t| t >= launched) {
            continue;
        }
        let wav = line.with_extension("wav");
        let about = std::fs::read(&line).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or(json!({}));
        let m = std::fs::metadata(&wav).ok();
        let seconds = m.as_ref().map_or(0.0, |m| m.len().saturating_sub(44) as f64 / f64::from(2 * SR));
        match m.and_then(|m| m.modified().ok()).filter(|_| seconds >= 1.0) {
            Some(ended) => out.push(CutOff { wav, about, seconds, ended }),
            None => {
                let _ = std::fs::remove_file(&wav);
                let _ = std::fs::remove_file(&line);
            }
        }
    }
    out.sort_by_key(|c| c.ended);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("blurt-mic-{}", std::process::id()));
        std::fs::create_dir_all(&d).unwrap();
        d.join(name)
    }

    /// (samples the header promises, samples there)
    fn read(p: &std::path::Path) -> (usize, usize) {
        let b = std::fs::read(p).unwrap();
        (u32::from_le_bytes(b[40..44].try_into().unwrap()) as usize / 2, (b.len() - 44) / 2)
    }

    #[test]
    fn a_recording_is_whole_while_it_is_being_said() {
        let p = tmp("live.wav");
        let w = WavFile::create(&p).unwrap();
        assert_eq!(read(&p), (0, 0));
        for _ in 0..125 {
            w.append(&[0.25; 320]); // 2.5 s
        }
        // nothing closed it, as in a crash: what was written is a wav of its own, at most a second short
        let t0 = std::time::Instant::now();
        while read(&p).0 < 2 * SR as usize && t0.elapsed().as_secs() < 5 {
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
        let (says, has) = read(&p);
        assert_eq!((says, has), (2 * SR as usize, 2 * SR as usize));
        assert_eq!(w.finish().unwrap(), 125 * 320);
        assert_eq!(read(&p), (125 * 320, 125 * 320));
        // the same bytes as one written in one go
        let q = tmp("once.wav");
        write_wav(&q, &vec![0.25; 125 * 320]).unwrap();
        assert_eq!(std::fs::read(&p).unwrap(), std::fs::read(&q).unwrap());
    }

    #[test]
    fn an_hour_stays_small_in_memory() {
        let mut a = TakeAudio::default();
        let minute: Vec<f32> = (0..60).flat_map(|s| vec![s as f32; SR as usize]).collect();
        for _ in 0..60 {
            a.add(&minute);
            a.forget();
        }
        let sr = SR as usize;
        assert_eq!(a.len(), 3600 * sr);
        assert!(a.held().len() <= 2 * KEPT + 60 * sr && a.x.capacity() * 4 < 40_000_000);
        // the same places as before anything left
        assert_eq!(a.part(3550 * sr, 3551 * sr), &vec![10.0; sr][..]);
        assert_eq!(a.part(3599 * sr, 3700 * sr).len(), sr);
        assert!(a.part(0, sr).is_empty());
    }

    #[test]
    fn a_note_waits_in_its_folder_until_it_is_kept() {
        let d = tmp("notes-kept");
        let mut a = NoteAudio::start(&d, "v1", &json!({"project": "p"}));
        a.add(&vec![0.5; 3 * SR as usize]);
        assert_eq!((a.len(), a.part(0, 10).len()), (3 * SR as usize, 10));
        assert_eq!(read(a.whole().unwrap()).1, 3 * SR as usize);
        let to = tmp("session").join("shots").join("001.wav");
        a.keep(&to).unwrap();
        assert_eq!(read(&to).1, 3 * SR as usize);
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 0);
        // not kept: nothing stays
        let mut b = NoteAudio::start(&d, "v2", &json!({}));
        b.add(&[0.5; 320]);
        drop(b);
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 0);
    }

    #[test]
    fn a_note_a_crash_cut_off_is_found() {
        let d = tmp("notes-cut");
        let begin = |tag: &str, seconds: usize| {
            let mut a = NoteAudio::start(&d, tag, &json!({"tag": tag}));
            a.add(&vec![0.5; seconds * SR as usize]);
            a.whole().unwrap();
            std::mem::forget(a); // as a crash: nothing cleans up
        };
        begin("long", 2);
        begin("slip", 0);
        std::thread::sleep(std::time::Duration::from_millis(30));
        let launched = std::time::SystemTime::now();
        std::thread::sleep(std::time::Duration::from_millis(30));
        begin("now", 2); // the one being said in this run
        let c = cut_off(&d, launched);
        assert_eq!(c.iter().map(|c| c.about["tag"].as_str().unwrap()).collect::<Vec<_>>(), ["long"]);
        assert_eq!(c[0].seconds, 2.0);
        assert!(!d.join("slip.json").exists() && d.join("now.json").exists());
    }

    #[test]
    fn a_take_not_kept_leaves_no_file() {
        let p = tmp("gone.wav");
        let w = WavFile::create(&p).unwrap();
        w.append(&[0.1; 320]);
        w.discard();
        assert!(!p.exists());
    }
}
