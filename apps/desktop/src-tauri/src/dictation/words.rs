//! The word list (`$BLURT_HOME/dictation/vocabulary.json`, dictation_vocab.py's file; the Mac's DictationVocabulary):
//! names and terms the speech model is biased toward and polish spells exactly. Every dictation request sends
//! `"vocab": true` (the speech server reads the file) and polish gets the active terms (engine.rs `vocab`). This is
//! the editing the Words list needs — add, remove (kept as removed, so a suggestion of it doesn't come back), rename,
//! accept a suggestion — on the file's own shape: a term is {"term", "sounds_like", "source", "state", "added",
//! "hits", "seen"}; only `active` ones are used. Pure: tests below.

use serde_json::{json, Value};

/// The file's format (dictation_vocab.py SCHEMA).
pub const SCHEMA: i64 = 3;

fn terms_mut(doc: &mut Value) -> &mut Vec<Value> {
    if !doc.is_object() {
        *doc = json!({});
    }
    if doc.get("schema").is_none() {
        doc["schema"] = json!(SCHEMA);
    }
    if !doc["terms"].is_array() {
        doc["terms"] = json!([]);
    }
    doc["terms"].as_array_mut().unwrap()
}

/// Schema 3 (2026-12-20): the suggestions made before go once. Nobody had judged them, and most were pieces of ordinary text;
/// since then only a name the cloud model confirmed is suggested (the Mac's DictationVocabulary.seed does the same).
pub fn migrate(doc: &mut Value) {
    if doc["schema"].as_i64().is_some_and(|s| s < SCHEMA) {
        terms_mut(doc).retain(|t| t["state"] != "suggested");
        doc["schema"] = json!(SCHEMA);
    }
}

fn same(a: &str, b: &str) -> bool {
    a.trim().to_lowercase() == b.trim().to_lowercase()
}

/// The terms in use: active ones (a term without a state is active, as the script reads it).
pub fn active(doc: &Value) -> Vec<Value> {
    doc["terms"]
        .as_array()
        .map(|a| a.iter().filter(|t| t["state"].as_str().unwrap_or("active") == "active").cloned().collect())
        .unwrap_or_default()
}

/// Every term but the removed and rejected ones, for the list (suggestions included, marked by their state).
pub fn listed(doc: &Value) -> Vec<Value> {
    doc["terms"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter(|t| !matches!(t["state"].as_str(), Some("removed" | "rejected")))
                .cloned()
                .collect()
        })
        .unwrap_or_default()
}

/// Add `term` (typed by the user: active at once; "a, b, c" adds each). One already there comes back active.
/// → how many were added or brought back.
pub fn add(doc: &mut Value, typed: &str, now: &str) -> usize {
    let mut n = 0;
    for term in typed.split([',', '，', '、', '\n']).map(str::trim).filter(|t| !t.is_empty()) {
        let terms = terms_mut(doc);
        if let Some(t) = terms.iter_mut().find(|t| same(t["term"].as_str().unwrap_or(""), term)) {
            if t["state"].as_str() != Some("active") {
                t["state"] = json!("active");
                n += 1;
            }
            continue;
        }
        terms.push(json!({"term": term, "sounds_like": [], "source": "manual", "state": "active", "added": now, "hits": 0, "seen": 0}));
        n += 1;
    }
    n
}

/// A list's words (Import: dictation_vocab.py `read-list`), each as `add` does, with what it is heard as. → the new ones.
pub fn add_list(doc: &mut Value, list: &[Value], now: &str) -> Vec<String> {
    let mut added = vec![];
    for w in list {
        let Some(term) = w["term"].as_str().map(str::trim).filter(|t| !t.is_empty()) else { continue };
        let terms = terms_mut(doc);
        let i = match terms.iter().position(|t| same(t["term"].as_str().unwrap_or(""), term)) {
            Some(i) => {
                if !matches!(terms[i]["state"].as_str(), None | Some("active")) {
                    terms[i]["state"] = json!("active");
                    terms[i]["source"] = json!("manual");
                    added.push(terms[i]["term"].as_str().unwrap_or(term).to_string());
                }
                i
            }
            None => {
                terms.push(json!({"term": term, "sounds_like": [], "source": "manual", "state": "active", "added": now, "hits": 0, "seen": 0}));
                added.push(term.to_string());
                terms.len() - 1
            }
        };
        if !terms[i]["sounds_like"].is_array() {
            terms[i]["sounds_like"] = json!([]);
        }
        let have = terms[i]["sounds_like"].as_array_mut().unwrap();
        for s in w["sounds_like"].as_array().into_iter().flatten() {
            if s.as_str().is_some_and(|x| x != term) && !have.contains(s) {
                have.push(s.clone());
            }
        }
    }
    added
}

/// The user's own words as a file other apps and spreadsheets read: a CSV of one column, a word a line.
pub fn csv(doc: &Value) -> String {
    active(doc)
        .iter()
        .filter(|t| matches!(t["source"].as_str(), None | Some("manual" | "learned")))
        .filter_map(|t| t["term"].as_str())
        .map(|t| if t.contains([',', '"', '\n']) { format!("\"{}\"\n", t.replace('"', "\"\"")) } else { format!("{t}\n") })
        .collect()
}

/// Remove `term`: kept as removed (so it isn't suggested again). → whether it was there.
pub fn remove(doc: &mut Value, term: &str) -> bool {
    set_state(doc, term, "removed")
}

/// A suggested term accepted (active) or turned down (rejected), or one removed brought back (Undo).
pub fn set_state(doc: &mut Value, term: &str, state: &str) -> bool {
    match terms_mut(doc).iter_mut().find(|t| same(t["term"].as_str().unwrap_or(""), term)) {
        Some(t) => {
            t["state"] = json!(state);
            true
        }
        None => false,
    }
}

/// Rename `from` to `to` (its sounds-like and hits stay). False when `from` isn't there or `to` is another term.
pub fn rename(doc: &mut Value, from: &str, to: &str) -> bool {
    let to = to.trim();
    if to.is_empty() {
        return false;
    }
    let terms = terms_mut(doc);
    if !same(from, to) && terms.iter().any(|t| same(t["term"].as_str().unwrap_or(""), to) && t["state"].as_str() != Some("removed")) {
        return false;
    }
    match terms.iter_mut().find(|t| same(t["term"].as_str().unwrap_or(""), from)) {
        Some(t) => {
            t["term"] = json!(to);
            true
        }
        None => false,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Learned {
    /// in use from now on
    Learned,
    /// listed, used the second time the same fix is made
    Suggested,
    /// in use already
    Known,
}

/// A name a voice edit spelled out, where `heard` stood (dictation_vocab.py `learn_fix`, not explicit; the Mac's
/// DictationVocabulary.learn): a known word gains `heard` as a sounds-like; a new one is a suggestion, used at once when only its
/// case or spacing was wrong. None: no word, or one the user removed.
pub fn learn(doc: &mut Value, heard: &str, fixed: &str, now: &str) -> Option<Learned> {
    let (h, f) = (heard.trim(), fixed.trim());
    if h.is_empty() || f.is_empty() || h == f || f.contains(['，', '。', '、', '；', '：', '！', '？', ',', ';', ':', '!', '?', '…']) {
        return None;
    }
    let key = |s: &str| s.to_lowercase().chars().filter(|c| !c.is_whitespace() && !"-_.·".contains(*c)).collect::<String>();
    let spelling = key(h) == key(f);
    let terms = terms_mut(doc);
    let Some(t) = terms.iter_mut().find(|t| t["term"].as_str() == Some(f)) else {
        let sounds = if spelling { vec![] } else { vec![h] };
        terms.push(json!({"term": f, "sounds_like": sounds, "source": "learned", "state": if spelling { "active" } else { "suggested" },
                          "added": now, "hits": 0, "seen": 1}));
        return Some(if spelling { Learned::Learned } else { Learned::Suggested });
    };
    let state = t["state"].as_str().unwrap_or("active").to_string();
    if matches!(state.as_str(), "rejected" | "removed") {
        return None;
    }
    if !spelling {
        if !t["sounds_like"].is_array() {
            t["sounds_like"] = json!([]);
        }
        let sounds = t["sounds_like"].as_array_mut().unwrap();
        if !sounds.iter().any(|s| s.as_str() == Some(h)) {
            sounds.push(json!(h));
        }
    }
    if state == "active" {
        t["hits"] = json!(t["hits"].as_i64().unwrap_or(0) + 1);
        return Some(Learned::Known);
    }
    let seen = t["seen"].as_i64().unwrap_or(0) + 1;
    t["seen"] = json!(seen);
    if seen < 2 {
        return Some(Learned::Suggested);
    }
    t["state"] = json!("active");
    Some(Learned::Learned)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn add_remove_rename() {
        let mut d = json!({});
        assert_eq!(add(&mut d, "Blurt, 豆包、Typeless", "2026-11-02"), 3);
        assert_eq!(d["schema"], SCHEMA);
        assert_eq!(active(&d).len(), 3);
        // already there: nothing new
        assert_eq!(add(&mut d, "blurt", "x"), 0);
        assert!(remove(&mut d, "豆包"));
        assert_eq!(active(&d).len(), 2);
        assert_eq!(listed(&d).len(), 2);
        // added again: back, not doubled
        assert_eq!(add(&mut d, "豆包", "x"), 1);
        assert_eq!(d["terms"].as_array().unwrap().len(), 3);
        assert!(rename(&mut d, "Typeless", "Typeless AI"));
        assert!(!rename(&mut d, "Typeless AI", "Blurt")); // another term's name
        assert!(rename(&mut d, "blurt", "Blurt")); // its own, re-cased
        assert!(!rename(&mut d, "nope", "x"));
        assert!(!remove(&mut d, "nope"));
    }

    #[test]
    fn old_suggestions_go_once() {
        let mut d = json!({"schema": 2, "terms": [{"term": "派子", "state": "suggested"}, {"term": "豆包", "state": "active"}, {"term": "以便", "state": "rejected"}]});
        migrate(&mut d);
        assert_eq!((d["schema"].as_i64(), d["terms"].as_array().unwrap().len()), (Some(3), 2));
        assert_eq!(learn(&mut d, "阿灵", "阿玲", "x"), Some(Learned::Suggested));
        migrate(&mut d);
        assert_eq!(d["terms"].as_array().unwrap().len(), 3); // the new ones stay
    }

    #[test]
    fn a_list_goes_in_and_out() {
        let mut d = json!({"terms": [{"term": "tmux"}, {"term": "豆包", "state": "removed", "source": "learned"}, {"term": "Swift", "source": "default"}]});
        let list = [json!({"term": "TMUX"}), json!({"term": "豆包", "sounds_like": ["豆宝"]}), json!({"term": "Smith, Lee", "sounds_like": ["smith lee", "Smith, Lee"]}), json!({"term": " "})];
        assert_eq!(add_list(&mut d, &list, "now"), ["豆包", "Smith, Lee"]);
        let t = active(&d);
        assert_eq!(t.len(), 4);
        assert_eq!((&t[1]["sounds_like"], &t[3]["sounds_like"]), (&json!(["豆宝"]), &json!(["smith lee"])));
        assert!(add_list(&mut d, &list, "now").is_empty());
        assert_eq!(csv(&d), "tmux\n豆包\n\"Smith, Lee\"\n");
    }

    #[test]
    fn a_name_spelled_out_is_learned_the_second_time() {
        let mut d = json!({"schema": 2, "terms": [{"term": "Blurt", "state": "active", "sounds_like": []}, {"term": "阿林", "state": "removed"}]});
        assert_eq!(learn(&mut d, "阿灵", "阿玲", "2026-12-10"), Some(Learned::Suggested));
        assert_eq!(active(&d).len(), 1);
        assert_eq!(learn(&mut d, "阿宁", " 阿玲 ", "x"), Some(Learned::Learned));
        let t = active(&d).into_iter().find(|t| t["term"] == "阿玲").unwrap();
        assert_eq!(t["sounds_like"], json!(["阿灵", "阿宁"]));
        // a word in use gains what it was heard as, once
        assert_eq!(learn(&mut d, "blurred", "Blurt", "x"), Some(Learned::Known));
        assert_eq!(learn(&mut d, "blurred", "Blurt", "x"), Some(Learned::Known));
        assert_eq!(active(&d)[0]["sounds_like"], json!(["blurred"]));
        // only its case was wrong: used at once
        assert_eq!(learn(&mut d, "claude code", "Claude Code", "x"), Some(Learned::Learned));
        // removed by the user, two words run together, nothing changed
        assert_eq!(learn(&mut d, "阿灵", "阿林", "x"), None);
        assert_eq!(learn(&mut d, "a", "会话，BA-3", "x"), None);
        assert_eq!(learn(&mut d, "same", "same", "x"), None);
    }

    #[test]
    fn suggestions_are_listed_not_used() {
        let mut d = json!({"terms": [{"term": "GIF", "state": "suggested"}, {"term": "Peep"}]});
        assert_eq!(active(&d).len(), 1); // a term without a state is active
        assert_eq!(listed(&d).len(), 2);
        assert!(set_state(&mut d, "gif", "active"));
        assert_eq!(active(&d).len(), 2);
        assert!(set_state(&mut d, "GIF", "rejected"));
        assert_eq!(listed(&d).len(), 1);
    }
}
