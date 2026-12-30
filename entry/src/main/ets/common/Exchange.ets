// The experimental "Import from CSV / Export to CSV / Import from JSON / Export to JSON" of the original, in its
// formats: CSV with the header "type, name, surname, yearMatter, date, notes" (commas in a value become spaces),
// JSON as a plain list of events {type, name, surname, favorite, yearMatter, originalDate, notes}. An import adds
// to the stored events; a duplicate (same name, surname and date) is replaced only with "Replace on conflict".
import { common } from '@kit.AbilityKit';
import { picker } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Event, EventData } from '../model/Event';
import { EventStore } from '../model/EventStore';
import { SettingsStore } from '../model/SettingsStore';
import { BackupResult, readText, toEvent, writeText } from './Backup';
import { Day } from './EventFormat';

const TAG = 'Exchange';

export enum ExchangeFormat {
  CSV,
  JSON
}

/** One event in the original's JSON: no id. */
interface ExchangeEvent {
  type: string;
  name: string;
  surname: string;
  favorite: boolean;
  yearMatter: boolean;
  originalDate: string;
  notes: string;
}

/** What an import ended with: the result and how many events it added or replaced. */
export class ImportOutcome {
  result: BackupResult = BackupResult.DONE;
  count: number = 0;
}

function clean(value: string): string {
  return value.split(',').join(' ').split('\n').join(' ');
}

/** The events as the original's CSV. */
export function toCsv(events: Event[]): string {
  let out = 'type, name, surname, yearMatter, date, notes\n';
  for (const e of events) {
    out += `${e.type},${clean(e.name)},${clean(e.surname)},${e.yearMatter},${e.originalDate},${clean(e.notes)}\n`;
  }
  return out;
}

/** The events as the original's JSON (no ids: they are the device's own). */
export function toJson(events: Event[]): string {
  const list = events.map((e: Event) => {
    const d = e.toJSON();
    const out: ExchangeEvent = {
      type: d.type, name: d.name, surname: d.surname, favorite: d.favorite, yearMatter: d.yearMatter,
      originalDate: d.originalDate, notes: d.notes
    };
    return out;
  });
  return JSON.stringify(list, null, 2);
}

/** The column of each field, read from the header row as the original does (by the names it contains). */
function columns(header: string): Map<string, number> {
  const map = new Map<string, number>();
  header.toLowerCase().split(',').forEach((raw: string, i: number) => {
    const c = raw.trim();
    if (c.includes('surname') || c.includes('last')) {
      map.set('surname', i);
    } else if (c.includes('name')) {
      map.set('name', i);
    } else if (c.includes('type')) {
      map.set('type', i);
    } else if (c.includes('year')) {
      map.set('yearMatter', i);
    } else if (c.includes('date')) {
      map.set('date', i);
    } else if (c.includes('note')) {
      map.set('notes', i);
    }
  });
  return map;
}

function cell(values: string[], map: Map<string, number>, key: string): string {
  const i = map.get(key);
  return i === undefined || i >= values.length ? '' : values[i].trim();
}

/** The events of a CSV text; rows without a name or a valid date are skipped. */
export function fromCsv(text: string): Event[] {
  const rows = text.split(/\r?\n/).filter((r: string) => r.trim() !== '');
  if (rows.length === 0 || !rows[0].toLowerCase().includes('date')) {
    return [];
  }
  const map = columns(rows[0]);
  const out: Event[] = [];
  for (let i = 1; i < rows.length; i++) {
    const v = rows[i].split(',');
    const d: EventData = {
      id: 0,
      type: cell(v, map, 'type').toUpperCase(),
      name: cell(v, map, 'name'),
      surname: cell(v, map, 'surname'),
      favorite: false,
      yearMatter: cell(v, map, 'yearMatter').toLowerCase() !== 'false',
      originalDate: cell(v, map, 'date'),
      notes: cell(v, map, 'notes')
    };
    const e = toEvent(d);
    if (e !== null) {
      out.push(e);
    }
  }
  return out;
}

/** The events of a JSON text (a list of events); null when it is no such list. */
export function fromJson(text: string): Event[] | null {
  let parsed: Object;
  try {
    parsed = JSON.parse(text) as Object;
  } catch (e) {
    return null;
  }
  if (!Array.isArray(parsed)) {
    return null;
  }
  const out: Event[] = [];
  for (const d of parsed as EventData[]) {
    const e = toEvent(d);
    if (e !== null) {
      out.push(e);
    }
  }
  return out;
}

function suffix(format: ExchangeFormat): string {
  return format === ExchangeFormat.CSV ? '.csv' : '.json';
}

/** Saves the events where the user picks, named BirdayCsv_<date>.csv or BirdayJson_<date>.json. */
export async function exportEvents(context: common.Context, format: ExchangeFormat): Promise<BackupResult> {
  const events = await EventStore.getInstance().list();
  if (events.length === 0) {
    return BackupResult.NOTHING;
  }
  try {
    const options = new picker.DocumentSaveOptions();
    const prefix = format === ExchangeFormat.CSV ? 'BirdayCsv_' : 'BirdayJson_';
    options.newFileNames = [`${prefix}${Day.today().iso()}${suffix(format)}`];
    const uris = await new picker.DocumentViewPicker(context).save(options);
    if (uris.length === 0) {
      return BackupResult.CANCELLED;
    }
    await writeText(uris[0], format === ExchangeFormat.CSV ? toCsv(events) : toJson(events));
    return BackupResult.DONE;
  } catch (e) {
    hilog.error(0x0001, TAG, 'export failed: %{public}s', JSON.stringify(e));
    return BackupResult.FAILED;
  }
}

/** Adds the events of a file the user picks, honouring "Replace on conflict". */
export async function importEvents(context: common.Context, format: ExchangeFormat): Promise<ImportOutcome> {
  const outcome = new ImportOutcome();
  let text: string;
  try {
    const options = new picker.DocumentSelectOptions();
    options.maxSelectNumber = 1;
    options.fileSuffixFilters = [suffix(format)];
    const uris = await new picker.DocumentViewPicker(context).select(options);
    if (uris.length === 0) {
      outcome.result = BackupResult.CANCELLED;
      return outcome;
    }
    text = readText(uris[0]);
  } catch (e) {
    hilog.error(0x0001, TAG, 'import failed: %{public}s', JSON.stringify(e));
    outcome.result = BackupResult.FAILED;
    return outcome;
  }
  const events = format === ExchangeFormat.CSV ? fromCsv(text) : fromJson(text);
  if (events === null) {
    outcome.result = BackupResult.INVALID;
    return outcome;
  }
  if (events.length === 0) {
    outcome.result = BackupResult.NOTHING;
    return outcome;
  }
  try {
    const replace = SettingsStore.getInstance().getFlag('replace_on_conflict');
    outcome.count = await EventStore.getInstance().importEvents(events, replace);
    return outcome;
  } catch (e) {
    hilog.error(0x0001, TAG, 'import failed: %{public}s', JSON.stringify(e));
    outcome.result = BackupResult.FAILED;
    return outcome;
  }
}
