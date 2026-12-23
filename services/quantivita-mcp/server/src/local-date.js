// One place that decides which calendar day an instant belongs to.
//
// Accounts have no stored time zone yet, so every account uses ACCOUNT_TIME_ZONE. When a
// per-account zone arrives, pass it as `timeZone`; nothing else needs to change.

export const ACCOUNT_TIME_ZONE = 'Europe/Amsterdam';

const QUARTER_MS = 15 * 60_000;
const MAX_CACHED = 50_000;
const zones = new Map();

function zone(timeZone) {
  let entry = zones.get(timeZone);
  if (!entry) {
    entry = {
      format: new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }),
      days: new Map(),
    };
    zones.set(timeZone, entry);
  }
  return entry;
}

/**
 * The local calendar date (YYYY-MM-DD) of an instant in `timeZone`. Accepts an ISO string, a
 * Date, or epoch milliseconds. Returns null when the value is not a valid instant.
 */
export function localDateOf(value, timeZone = ACCOUNT_TIME_ZONE) {
  if (value === null || value === undefined || value === '') return null;
  const ms = value instanceof Date ? value.getTime() : typeof value === 'number' ? value : Date.parse(String(value));
  if (!Number.isFinite(ms)) return null;
  // UTC offsets are whole quarters of an hour, so every instant in one quarter shares a date.
  const quarter = Math.floor(ms / QUARTER_MS);
  const { format, days } = zone(timeZone);
  let day = days.get(quarter);
  if (!day) {
    day = format.format(ms);
    if (days.size >= MAX_CACHED) days.clear();
    days.set(quarter, day);
  }
  return day;
}
