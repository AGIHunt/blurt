//! The layout a kind of app takes (the Mac's BlurtCore `DictationStyleVariant`), after polish and before the fit at the
//! cursor: a terminal gets one line — several pasted at once run, or collapse into "[Pasted N lines]" — unless the user
//! asked for a list; an editor keeps its line breaks; a chat gets no blank lines. Pure: the one-line cases are the Mac's,
//! tests/fixtures/dictation_layout.json. (The Mac also drops a one-sentence chat message's final stop; that isn't done
//! here: docs/design/windows-parity/dictation.md.)

use super::apps::Category;
use super::stitch::is_cjk;

/// → the text for this app, and what changed ("blank_lines", "one_line"). `list`: it was typed as a list.
pub fn apply(text: &str, category: Category, terminal: bool, list: bool) -> (String, Option<&'static str>) {
    if terminal {
        if !list && text.contains('\n') {
            return (one_line(text), Some("one_line"));
        }
    } else if category == Category::Chat {
        let squeezed = squeeze(text);
        if squeezed != text {
            return (squeezed, Some("blank_lines"));
        }
    }
    (text.to_string(), None)
}

/// Blank lines out: the lines follow each other.
fn squeeze(text: &str) -> String {
    let mut out: Vec<&str> = vec![];
    for (i, l) in text.split('\n').enumerate() {
        if i == 0 || !l.trim_matches([' ', '\t']).is_empty() {
            out.push(l);
        }
    }
    let mut s = out.join("\n");
    if text.ends_with('\n') {
        s.push('\n');
    }
    s
}

/// Line breaks out: a space between Latin words, nothing between CJK characters.
pub fn one_line(text: &str) -> String {
    let mut out = String::new();
    for part in text.split('\n').map(str::trim).filter(|p| !p.is_empty()) {
        if let (Some(a), Some(b)) = (out.chars().last(), part.chars().next()) {
            if !(is_cjk(a) || is_cjk(b) || "，。！？：；、".contains(a)) {
                out.push(' ');
            }
        }
        out.push_str(part);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    #[test]
    fn one_line_as_on_the_mac() {
        let p = concat!(env!("CARGO_MANIFEST_DIR"), "/../../../tests/fixtures/dictation_layout.json");
        let v: Value = serde_json::from_str(&std::fs::read_to_string(p).unwrap()).unwrap();
        for c in v["one_line"].as_array().unwrap() {
            assert_eq!(one_line(c["text"].as_str().unwrap()), c["want"].as_str().unwrap());
        }
    }

    #[test]
    fn each_kind_of_app_gets_its_layout() {
        let t = "一。\n\n二。";
        assert_eq!(apply(t, Category::Code, false, false), (t.to_string(), None)); // an editor
        assert_eq!(apply(t, Category::Code, true, false), ("一。二。".to_string(), Some("one_line")));
        assert_eq!(apply("- a\n- b", Category::Code, true, true), ("- a\n- b".to_string(), None)); // asked for
        assert_eq!(apply(t, Category::Chat, false, false), ("一。\n二。".to_string(), Some("blank_lines")));
        assert_eq!(apply("one\ntwo", Category::Chat, false, false), ("one\ntwo".to_string(), None));
        assert_eq!(apply(t, Category::Notes, false, false), (t.to_string(), None));
    }
}
