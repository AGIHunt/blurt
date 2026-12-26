//! What GNOME holds of our shortcuts (`~/.blurt/portal/shortcuts.json`), and under which ids (docs/design/linux-port.md
//! §The shortcuts). The GlobalShortcuts portal tells an app nothing before it asks, and three things about it shape this:
//!
//! * GNOME asks the user only when an id is new to it. An id it knows keeps the keys it was accepted with, whatever we
//!   propose: a key changed in Blurt is offered under a new id (`snap`, then `snap-2`), and GNOME asks about it.
//! * Its list is replaced by what the last bind named: the ids go together, or the ones left out are forgotten.
//! * Cancel refuses all that was new. We remember it: the next launch doesn't ask again by itself, Home says so and asks.

use std::collections::{BTreeMap, BTreeSet};

use serde::{Deserialize, Serialize};

/// Who wants the shortcuts bound: that decides which ids GNOME may be asked about.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Ask {
    /// a launch: everything but what the user refused
    Launch,
    /// the user asked for them (Home's Add…, Restore Defaults)
    All,
    /// the user changed or turned on these actions
    These(Vec<String>),
    /// nothing new: what GNOME has already
    Nothing,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Ledger {
    /// action → the id it goes by; none: its own name
    ids: BTreeMap<String, String>,
    accepted: BTreeSet<String>,
    refused: BTreeSet<String>,
    /// Esc, held while a take listens (its own app id, so its own question): its key as the lines name it, "" refused, None never asked
    pub esc: Option<String>,
}

/// The action an id stands for: "snap-2" → "snap".
pub fn action_of(id: &str) -> &str {
    match id.rsplit_once('-') {
        Some((a, n)) if !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()) => a,
        _ => id,
    }
}

impl Ledger {
    pub fn id(&self, action: &str) -> String {
        self.ids.get(action).cloned().unwrap_or_else(|| action.to_string())
    }

    fn has(&self, action: &str) -> bool {
        self.accepted.contains(&self.id(action))
    }

    /// This action's key changes: GNOME keeps the old one for an id it knows, so it gets the next.
    pub fn renew(&mut self, action: &str) {
        let id = self.id(action);
        if !self.accepted.contains(&id) {
            return;
        }
        let n = id.rsplit_once('-').and_then(|(_, n)| n.parse::<u32>().ok()).unwrap_or(1);
        self.ids.insert(action.to_string(), format!("{action}-{}", n + 1));
    }

    /// The actions to name in a bind, of those wanted.
    pub fn request<'a>(&self, wanted: &[&'a str], ask: &Ask) -> Vec<&'a str> {
        wanted
            .iter()
            .copied()
            .filter(|a| {
                self.has(a)
                    || match ask {
                        Ask::All => true,
                        Ask::Launch => !self.refused.contains(&self.id(a)),
                        Ask::These(l) => l.iter().any(|x| x == a),
                        Ask::Nothing => false,
                    }
            })
            .collect()
    }

    /// GNOME answered with these ids: they are its whole list now.
    pub fn bound<'a>(&mut self, got: impl Iterator<Item = &'a str>) {
        self.accepted = got.map(str::to_string).collect();
        let accepted = &self.accepted;
        self.refused.retain(|id| !accepted.contains(id));
    }

    /// The user said Cancel to `asked`; `was`: the ledger before it. A changed key is the old one again, a new one is
    /// refused.
    pub fn denied(was: &Ledger, asked: &[&str]) -> Ledger {
        let mut l = was.clone();
        for a in asked {
            if !l.has(a) {
                l.refused.insert(l.id(a));
            }
        }
        l
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bound(l: &mut Ledger, actions: &[&str]) {
        let ids: Vec<String> = actions.iter().map(|a| l.id(a)).collect();
        l.bound(ids.iter().map(String::as_str));
    }

    #[test]
    fn ids_read_back_as_actions() {
        assert_eq!(action_of("snap"), "snap");
        assert_eq!(action_of("snap-2"), "snap");
        assert_eq!(action_of("snap-14"), "snap");
        assert_eq!(action_of("odd-name"), "odd-name");
        assert_eq!(action_of("odd-"), "odd-");
    }

    #[test]
    fn cancel_is_not_asked_again_by_itself() {
        let l = Ledger::default();
        let all = ["record", "snap"];
        assert_eq!(l.request(&all, &Ask::Launch), all);
        let l = Ledger::denied(&l, &all);
        assert!(l.request(&all, &Ask::Launch).is_empty());
        assert!(l.request(&all, &Ask::Nothing).is_empty());
        assert_eq!(l.request(&all, &Ask::All), all); // Home's Add…
        assert_eq!(l.request(&all, &Ask::These(vec!["snap".into()])), ["snap"]); // a key set in Settings
    }

    #[test]
    fn a_shortcut_added_by_a_later_version_is_asked_with_the_ones_there_are() {
        let mut l = Ledger::default();
        bound(&mut l, &["record", "snap"]);
        let all = ["record", "snap", "cards"];
        assert_eq!(l.request(&all, &Ask::Launch), all);
        // refused: the others stay, and are named again so GNOME doesn't forget them
        let l = Ledger::denied(&l, &all);
        assert_eq!(l.request(&all, &Ask::Launch), ["record", "snap"]);
    }

    #[test]
    fn a_changed_key_gets_a_new_id_and_cancel_brings_the_old_one_back() {
        let mut l = Ledger::default();
        bound(&mut l, &["record", "snap"]);
        let was = l.clone();
        l.renew("snap");
        assert_eq!((l.id("snap").as_str(), l.id("record").as_str()), ("snap-2", "record"));
        let ask = Ask::These(vec!["snap".into()]);
        assert_eq!(l.request(&["record", "snap"], &ask), ["record", "snap"]);
        let back = Ledger::denied(&was, &["record", "snap"]);
        assert_eq!(back, was);
        // accepted: that id is known now, the next change needs another
        bound(&mut l, &["record", "snap"]);
        l.renew("snap");
        assert_eq!(l.id("snap"), "snap-3");
        // never accepted: GNOME doesn't know the id, it can go again
        let mut n = Ledger::default();
        n.renew("snap");
        assert_eq!(n.id("snap"), "snap");
    }

    #[test]
    fn an_older_or_broken_file_reads_as_nothing_known() {
        assert_eq!(serde_json::from_str::<Ledger>("{}").unwrap(), Ledger::default());
        let mut l = Ledger { esc: Some("Esc".into()), ..Ledger::default() };
        bound(&mut l, &["snap"]);
        assert_eq!(serde_json::from_str::<Ledger>(&serde_json::to_string(&l).unwrap()).unwrap(), l);
    }
}
