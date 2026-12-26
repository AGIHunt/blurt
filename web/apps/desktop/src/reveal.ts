// "Show in File Explorer" / "Show in Files" (GNOME): the one label of Show in Folder everywhere in the window. The
// platform comes from the app's status (api.status notes it).
import { setDesk, t } from './i18n';

let gnome = false;

export function notePlatform(platform: string | null | undefined): void {
  gnome = platform === 'gnome';
  if (platform) setDesk(platform); // the strings' .linux variants
}

export const revealLabel = (): string => t(gnome ? 'mw.reveal.files' : 'mw.reveal');

/** A received file's button on the viewer's files card (remote-files.md Copy): Show in Folder on Windows, Show in Files on Linux. */
export const revealFolderLabel = (): string => t(gnome ? 'mw.reveal.files' : 'detail.reveal');
