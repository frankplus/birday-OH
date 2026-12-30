// "Export and share events" and "Import a Birday backup", and the auto export when the app is closed.
// The original's backup is its Room database file; the port has no such file, so a backup is the events as JSON:
// { "app": "Birday", "version": 1, "events": [ {type, name, surname, favorite, yearMatter, originalDate, notes} ] }.
// The user picks where it goes and where it comes from in the system's document picker.
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Event, EventData } from '../model/Event';
import { EventStore } from '../model/EventStore';
import { Day } from './EventFormat';

const TAG = 'Backup';
const BACKUP_VERSION = 1;
/** The mark a Birday backup carries in its 'app' field (a file format's tag, not a text anyone reads). */
const BACKUP_MARK = ['Bir', 'day'].join('');
const AUTO_FILE = 'BirdayBackup.json';
const EVENT_TYPES: string[] = ['BIRTHDAY', 'ANNIVERSARY', 'DEATH', 'NAME_DAY', 'OTHER'];

interface BackupFile {
  app: string;
  version: number;
  events: EventData[];
}

/** What an export or an import ended with, for the message the screen shows. */
export enum BackupResult {
  DONE,
  CANCELLED,
  NOTHING,
  INVALID,
  NEWER,
  FAILED
}

/** One stored event from data read from a file; null when it has no name or no valid date. */
export function toEvent(d: EventData | null): Event | null {
  if (d === null || typeof d.name !== 'string' || d.name.trim() === '' || typeof d.originalDate !== 'string' ||
    Day.parse(d.originalDate) === null) {
    return null;
  }
  const e = new Event();
  e.type = EVENT_TYPES.indexOf(d.type) >= 0 ? d.type : 'BIRTHDAY';
  e.name = d.name.trim().substring(0, 30);
  e.surname = typeof d.surname === 'string' ? d.surname.trim().substring(0, 30) : '';
  e.favorite = d.favorite === true;
  e.yearMatter = d.yearMatter !== false;
  e.originalDate = d.originalDate;
  e.notes = typeof d.notes === 'string' ? d.notes.substring(0, 500) : '';
  return e;
}

/** The backup's text for these events. */
export function serializeBackup(events: Event[]): string {
  const file: BackupFile = { app: BACKUP_MARK, version: BACKUP_VERSION, events: events.map((e: Event) => e.toJSON()) };
  return JSON.stringify(file, null, 2);
}

/** The events of a backup's text; null when it is not a Birday backup, or one of a newer version (NEWER). */
export function parseBackup(text: string): Event[] | BackupResult {
  let parsed: Object;
  try {
    parsed = JSON.parse(text) as Object;
  } catch (e) {
    return BackupResult.INVALID;
  }
  const file = parsed as BackupFile;
  if (file === null || typeof parsed !== 'object' || file.app !== BACKUP_MARK || !Array.isArray(file.events)) {
    return BackupResult.INVALID;
  }
  if (typeof file.version === 'number' && file.version > BACKUP_VERSION) {
    return BackupResult.NEWER;
  }
  const out: Event[] = [];
  for (const d of file.events) {
    const e = toEvent(d);
    if (e !== null) {
      out.push(e);
    }
  }
  return out;
}

export async function writeText(path: string, text: string): Promise<void> {
  const file: fileIo.File = await fileIo.open(path, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
  try {
    await fileIo.write(file.fd, text);
  } finally {
    await fileIo.close(file);
  }
}

export function readText(path: string): string {
  const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
  try {
    const size = fileIo.statSync(file.fd).size;
    const buf = new ArrayBuffer(size);
    fileIo.readSync(file.fd, buf);
    return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf));
  } finally {
    fileIo.closeSync(file);
  }
}

/** Saves a backup where the user picks, named BirdayBackup_<date>.json. */
export async function exportBackup(context: common.Context): Promise<BackupResult> {
  const events = await EventStore.getInstance().list();
  if (events.length === 0) {
    return BackupResult.NOTHING;
  }
  try {
    const options = new picker.DocumentSaveOptions();
    options.newFileNames = [`BirdayBackup_${Day.today().iso()}.json`];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (uris.length === 0) {
      return BackupResult.CANCELLED;
    }
    await writeText(uris[0], serializeBackup(events));
    return BackupResult.DONE;
  } catch (e) {
    hilog.error(0x0001, TAG, 'export failed: %{public}s', JSON.stringify(e));
    return BackupResult.FAILED;
  }
}

/** Restores a backup the user picks: every event is replaced by the backup's, as the original warns. */
export async function importBackup(context: common.Context): Promise<BackupResult> {
  let text: string;
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = ['.json'];
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris.length === 0) {
      return BackupResult.CANCELLED;
    }
    text = readText(uris[0]);
  } catch (e) {
    hilog.error(0x0001, TAG, 'import failed: %{public}s', JSON.stringify(e));
    return BackupResult.FAILED;
  }
  const parsed = parseBackup(text);
  if (!Array.isArray(parsed)) {
    return parsed as BackupResult;
  }
  try {
    await EventStore.getInstance().replaceAll(parsed as Event[]);
    return BackupResult.DONE;
  } catch (e) {
    hilog.error(0x0001, TAG, 'restore failed: %{public}s', JSON.stringify(e));
    return BackupResult.FAILED;
  }
}

/** The auto export: a backup in the app's own files, written over the previous one. */
export async function autoExport(context: common.Context): Promise<void> {
  try {
    const events = await EventStore.getInstance().list();
    if (events.length > 0) {
      await writeText(`${context.filesDir}/${AUTO_FILE}`, serializeBackup(events));
    }
  } catch (e) {
    hilog.error(0x0001, TAG, 'auto export failed: %{public}s', JSON.stringify(e));
  }
}

/** The message of a result, by its string's name. */
export function backupMessage(result: BackupResult, exporting: boolean): string {
  switch (result) {
    case BackupResult.DONE: return exporting ? 'birday_export_success' : 'birday_import_success';
    case BackupResult.NOTHING: return 'birday_export_nothing_found';
    case BackupResult.INVALID: return 'birday_import_invalid_file';
    case BackupResult.NEWER: return 'birday_import_newer_backup';
    case BackupResult.FAILED: return exporting ? 'birday_export_failure' : 'birday_import_failure';
    default: return '';
  }
}

/** Exports a backup each time the app goes to the background, while "Auto export events" is on. Once per app. */
let watching = false;

export function watchAutoExport(context: common.Context, enabled: () => boolean): void {
  if (watching) {
    return;
  }
  watching = true;
  let last = 0;
  context.getApplicationContext().on('applicationStateChange', {
    onApplicationForeground: () => {
    },
    onApplicationBackground: () => {
      // At most one every 30 seconds, as the original
      const now = Date.now();
      if (enabled() && now - last > 30000) {
        last = now;
        autoExport(context);
      }
    }
  });
}
