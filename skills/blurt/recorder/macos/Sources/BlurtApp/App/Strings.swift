// K10 shorthands for P4's string tables (Sources/BlurtApp/Resources/{en,zh-Hans}.lproj): the key's first part picks
// the table — main.* / menu.* / app.* / notify.* → Main, settings.* / onboarding.* → Settings, anything else
// (kind.*, work.*, session.*, project.*, job.*, action.*…) → Common; dictation.* → Dictation; home.* / feature.* → Home;
// cards.* → Cards; phone.* / viewer.* / remote.* → Phone.
//   T("main.place.inbox")                   Loc.t("main.place.inbox", table: "Main")
//   T("main.open.failed", name)             %@ / %ld placeholders
//   TP("main.items.count", n)               Loc.plural(…, count: n) — the .stringsdict entry
import BlurtCore

func table(of key: String) -> String {
    switch key.prefix { $0 != "." } {
    case "main", "menu", "app", "notify": return "Main"
    case "settings", "onboarding": return "Settings"
    case "dictation": return "Dictation"
    case "home", "feature": return "Home"          // the Home page and the capabilities' names (Capabilities.swift)
    case "cards": return "Cards"                   // the Cards page
    case "phone", "viewer", "remote": return "Phone" // the Phone page; the computers this one drives (Viewer/); the host's bar
    default: return "Common"
    }
}

func T(_ key: String, _ args: CVarArg...) -> String { Loc.format(Loc.string(key, table: table(of: key)), args) }

/// A line with the dictation key in it: "按一下 fn", and without the space where the key's own name is Chinese ("按一下右 Option").
func T(_ key: String, pressing name: String) -> String { Loc.tightened(T(key, name), at: name) }

func TP(_ key: String, _ count: Int, _ args: CVarArg...) -> String { Loc.format(Loc.string(key, table: table(of: key)), [count] + args) }
