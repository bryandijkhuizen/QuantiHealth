import assert from 'node:assert/strict';
import test from 'node:test';
import { mergeByDate } from '../src/workout-docs.js';
import { metricHistory } from '../src/metric-history.js';

// What an app before the day-row format left behind: a snapshot with 0 for "missing".
const legacy = {
  date: '2026-12-20', recoveryScore: 63, sleepScore: 71, sleepMinutes: 412, hrvMs: 48, restingHeartBpm: 52,
  respiratoryRate: 0, oxygenSaturation: 0, activeEnergyKcal: 310, basalEnergyKcal: 900, dietaryEnergyKcal: 0,
  bodyTemperatureC: 0, wristTemperatureC: 0, steps: 4200, bodyMassKg: 80.2, strainNote: 'kept',
};
const computed = (fields) => ({
  date: '2026-12-20', timeZone: 'Europe/Amsterdam', computedAt: '2026-12-23T09:00:00Z', scoreVersion: 2, ...fields,
});

test('a computed day row replaces the Health values of its day', () => {
  const [day] = mergeByDate([legacy], [computed({
    recoveryScore: 44, sleepScore: null, sleepMinutes: null, hrvMs: null, restingHeartBpm: 55,
    activeEnergyKcal: 640, basalEnergyKcal: 1710, steps: 9100, bodyMassKg: null,
  })]);
  assert.equal(day.recoveryScore, 44);
  assert.equal(day.steps, 9100);
  assert.equal(day.restingHeartBpm, 55);
  // null means "read, nothing measured": the old snapshot value goes, and no null is stored.
  for (const key of ['hrvMs', 'sleepMinutes', 'sleepScore']) assert.equal(key in day, false, key);
  // A stored weight is the exception: Apple Health may no longer return an old entry.
  assert.equal(day.bodyMassKg, 80.2);
  // Health fields the phone left out lose the old 0, so missing is no longer a number.
  for (const key of ['respiratoryRate', 'oxygenSaturation', 'dietaryEnergyKcal', 'bodyTemperatureC', 'wristTemperatureC']) {
    assert.equal(key in day, false, key);
  }
  assert.equal(day.strainNote, 'kept');
  assert.equal(day.timeZone, 'Europe/Amsterdam');
  assert.equal(day.scoreVersion, 2);
  assert.equal(Object.values(day).includes(null), false);
});

test('a Health field the phone could not read keeps its real value', () => {
  const [day] = mergeByDate([legacy], [computed({ steps: 9100 })]);
  assert.equal(day.hrvMs, 48);
  assert.equal(day.bodyMassKg, 80.2);
  assert.equal(day.steps, 9100);
});

test('an older computation does not replace a newer one, a newer one does', () => {
  const newer = computed({ steps: 9100 });
  const older = { ...computed({ steps: 100 }), computedAt: '2026-12-22T09:00:00Z' };
  assert.equal(mergeByDate([newer], [older])[0].steps, 9100);
  assert.equal(mergeByDate([older], [newer])[0].steps, 9100);
});

test('rows from older app versions still merge field by field', () => {
  const rows = mergeByDate(
    [legacy, { date: '2026-12-19', steps: 100 }],
    [{ date: '2026-12-20', activeEnergyKcal: 500 }, { date: '2026-12-21', bodyMassKg: 80 }, { steps: 1 }],
  );
  assert.deepEqual(rows.map((row) => row.date), ['2026-12-19', '2026-12-20', '2026-12-21']);
  assert.deepEqual(rows[1], { ...legacy, activeEnergyKcal: 500 });
  // A legacy 0 is stored as before.
  assert.equal(mergeByDate([], [{ date: '2026-12-22', hrvMs: 0 }])[0].hrvMs, 0);
});

test('an old-format upload cannot spoil a computed day row', () => {
  const stored = mergeByDate([], [computed({ steps: 9100, hrvMs: 61, recoveryScore: 44, sleepMinutes: null })]);
  const [day] = mergeByDate(stored, [{
    date: '2026-12-20', steps: 300, hrvMs: 48, recoveryScore: 63, sleepMinutes: 412, wristTemperatureC: 0,
    bodyMassKg: 80.2, vo2Max: 45, strainNote: 'from elsewhere',
  }]);
  assert.equal(day.steps, 9100);
  assert.equal(day.hrvMs, 61);
  assert.equal(day.recoveryScore, 44);
  for (const key of ['sleepMinutes', 'wristTemperatureC', 'bodyMassKg', 'vo2Max']) assert.equal(key in day, false, key);
  assert.equal(day.computedAt, '2026-12-23T09:00:00Z');
  // Fields outside the Health values still merge.
  assert.equal(day.strainNote, 'from elsewhere');
  // A day without a computed row keeps the old behaviour.
  assert.equal(mergeByDate(stored, [{ date: '2026-12-19', steps: 300 }])[0].steps, 300);
});

test('a computed row for a new date is stored without nulls', () => {
  const [day] = mergeByDate([], [computed({ steps: 5000, hrvMs: null })]);
  assert.deepEqual(day, computed({ steps: 5000 }));
});

test('get_metric_history treats cleared and null values as missing', () => {
  const daily = mergeByDate(
    [legacy, { date: '2026-12-21', hrvMs: 51, recoveryScore: 70 }],
    [computed({ hrvMs: null, recoveryScore: 44 })],
  );
  const now = Date.parse('2026-12-23T10:00:00Z');
  const hrv = metricHistory(daily, { metric: 'hrvMs' }, now);
  assert.deepEqual(hrv.points.map((point) => point.date), ['2026-12-21']);
  assert.equal(hrv.summary.mean, 51);
  assert.equal(metricHistory([{ date: '2026-12-20', hrvMs: null }], { metric: 'hrvMs' }, now).summary, null);
  assert.deepEqual(metricHistory(daily, { metric: 'recoveryScore' }, now).points.map((point) => point.value), [44, 70]);
});

test('a day without a weight measurement keeps the stored weight, a new measurement replaces it', () => {
  const [kept] = mergeByDate([legacy], [computed({ bodyMassKg: null })]);
  assert.equal(kept.bodyMassKg, 80.2);
  const [again] = mergeByDate([kept], [computed({ computedAt: '2026-12-24T09:00:00Z', bodyMassKg: null })]);
  assert.equal(again.bodyMassKg, 80.2);
  const [measured] = mergeByDate([kept], [computed({ computedAt: '2026-12-24T09:00:00Z', bodyMassKg: 79.4 })]);
  assert.equal(measured.bodyMassKg, 79.4);
  const [none] = mergeByDate([], [computed({ bodyMassKg: null })]);
  assert.equal('bodyMassKg' in none, false);
});
