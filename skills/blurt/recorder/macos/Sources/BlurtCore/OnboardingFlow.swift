// The setup assistant's steps (BlurtApp Onboarding.swift):
//   0  the keyboard: press the dictation key, see what the others do
//   1  dictation: its key and permissions      ┐
//   2  dictation: the speech model             ├ only while Dictation is on
//   3  the keyboard again: try it              ┘
// With Dictation off the first step is the whole assistant (its primary is Done). Nothing of dictation's is read before
// the first run's first step is left (or its dictation key pressed) — macOS's language files, the model list — and no
// model downloads unasked (the founder, 2026-11-21): the models step offers the recogniser with its size.
import Foundation

public enum OnboardingFlow {
    public static let allSteps = 4

    public static func steps(off: Set<Capability>) -> Int { off.contains(.dictation) ? 1 : allSteps }

    /// A step asked for (a resumed first run, "Set Up Speech…" from the menu) as one that exists now.
    public static func clamp(_ step: Int, off: Set<Capability>) -> Int { min(max(step, 0), steps(off: off) - 1) }

    public static func isLast(_ step: Int, off: Set<Capability>) -> Bool { step >= steps(off: off) - 1 }

    /// A shortcut pressed with the keyboard page in front says there what it does, and nothing is captured — except the one
    /// that ends what runs now: ⌥R a recording (or its 3-2-1), ⌥V a voice note.
    public static func explains(_ a: HotkeyCenter.Action, recording: Bool, voiceNote: Bool) -> Bool {
        !(a == .toggleRecord && recording || a == .voice && voiceNote)
    }

    /// Dictation's own setup may start: its switch is on, and — on the first run — the user has gone past the
    /// first step. (Opened again later it reads at once.)
    public static func setsUpDictation(off: Set<Capability>, firstRun: Bool, step: Int) -> Bool {
        !off.contains(.dictation) && (!firstRun || step > 0)
    }
}
