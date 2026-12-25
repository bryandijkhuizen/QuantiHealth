// Every body measurement of one account in one list: weight per day and height from
// Apple Health, plus what the user logged in Progressa (weight, body fat, circumferences).

const UNITS = {
  weight: 'kg', body_fat: '%', height: 'cm', chest: 'cm', waist: 'cm', left_arm: 'cm',
  right_arm: 'cm', hips: 'cm', left_thigh: 'cm', right_thigh: 'cm', neck: 'cm',
};
export const BODY_MEASUREMENT_TYPES = Object.keys(UNITS);
const RANGE_DAYS = { '7d': 7, '30d': 30, '90d': 90, '180d': 180, '365d': 365 };
const round = (value) => Math.round(value * 10) / 10;

export function bodyMeasurements(data, progressaRows, args = {}, now = Date.now()) {
  const all = [];
  for (const day of data?.daily || []) {
    const kg = Number(day?.bodyMassKg);
    if (day?.date && kg > 0) {
      all.push({ date: String(day.date).slice(0, 10), measuredAt: null, type: 'weight', value: round(kg), unit: 'kg', source: 'apple_health' });
    }
  }
  for (const row of progressaRows || []) {
    const type = String(row?.type || '').toLowerCase();
    const value = Number(row?.value);
    const time = Date.parse(row?.measured_at);
    if (!UNITS[type] || !(value > 0) || !Number.isFinite(time)) continue;
    const measuredAt = new Date(time).toISOString();
    const entry = { date: measuredAt.slice(0, 10), measuredAt, type, value: round(value), unit: UNITS[type], source: 'progressa' };
    if (row.note) entry.note = String(row.note);
    all.push(entry);
  }
  // The same weight on the same day from both sources is one measurement; Progressa's has the time.
  const logged = new Set(all.filter((entry) => entry.source === 'progressa').map((entry) => `${entry.date}|${entry.type}|${entry.value}`));
  const key = (entry) => entry.measuredAt || `${entry.date}T00:00:00.000Z`;
  let entries = all
    .filter((entry) => entry.source === 'progressa' || !logged.has(`${entry.date}|${entry.type}|${entry.value}`))
    .sort((a, b) => key(a).localeCompare(key(b)));

  // The latest value of every type, whatever the asked period.
  const latest = {};
  for (const entry of entries) latest[entry.type] = { value: entry.value, unit: entry.unit, date: entry.date, source: entry.source };
  const heightCm = Number(data?.profile?.heightCm);
  if (heightCm > 0) latest.height = { value: Math.round(heightCm), unit: 'cm', date: null, source: 'apple_health' };

  const days = RANGE_DAYS[String(args.range || '')];
  const from = args.from ? String(args.from).slice(0, 10) : days ? new Date(now - days * 86_400_000).toISOString().slice(0, 10) : '';
  const to = args.to ? String(args.to).slice(0, 10) : '9999';
  const types = args.types?.length ? new Set(args.types) : null;
  entries = entries.filter((entry) => entry.date >= from && entry.date <= to && (!types || types.has(entry.type)));
  if (args.limit) entries = entries.slice(-Number(args.limit));

  return {
    entries,
    count: entries.length,
    latest,
    progressaIncluded: Array.isArray(progressaRows),
    note: 'Weight per day and height come from Apple Health; everything else is logged in Progressa. '
      + (Array.isArray(progressaRows) ? '' : 'Progressa is not linked or could not be read, so only Apple Health values are listed. ')
      + 'A type that is missing was never measured.',
  };
}
