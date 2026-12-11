// Open a setting from anywhere in the window, by the link blurt://settings takes ("speech", "dictation/dictation.key";
// none: the Settings page where it was left). The window (App.tsx) goes to the page that has it (catalog.ts `target`).
type Open = (link?: string | null, o?: { checkUpdates?: boolean }) => void;
let open: Open = () => {};
export const onOpenSettings = (f: Open) => {
  open = f;
};
export const openSettings: Open = (link, o) => open(link, o);
