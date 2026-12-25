import assert from 'node:assert/strict';
import test from 'node:test';
import { bodyMeasurements } from '../src/body-measurements.js';

const data = {
  profile: { heightCm: 183.4 },
  daily: [
    { date: '2026-11-01', bodyMassKg: 80.04 },
    { date: '2026-12-01', bodyMassKg: 79.2 },
    { date: '2026-12-02', recoveryScore: 70 },
  ],
};
const rows = [
  { type: 'WAIST', value: 84, measured_at: '2026-11-20T07:00:00Z', note: 'morning' },
  { type: 'WAIST', value: 83.2, measured_at: '2026-12-10T07:00:00Z' },
  { type: 'BODY_FAT', value: 14.5, measured_at: '2026-12-10T07:01:00Z' },
  { type: 'WEIGHT', value: 79.2, measured_at: '2026-12-01T06:30:00Z' },
  { type: 'UNKNOWN', value: 5, measured_at: '2026-12-01T06:30:00Z' },
  { type: 'NECK', value: 0, measured_at: '2026-12-01T06:30:00Z' },
];
const now = Date.parse('2026-12-25T12:00:00Z');

test('body measurements join Apple Health and Progressa without doubles', () => {
  const all = bodyMeasurements(data, rows, {}, now);
  assert.deepEqual(all.entries.map((entry) => [entry.date, entry.type, entry.value, entry.source]), [
    ['2026-11-01', 'weight', 80, 'apple_health'],
    ['2026-11-20', 'waist', 84, 'progressa'],
    ['2026-12-01', 'weight', 79.2, 'progressa'],
    ['2026-12-10', 'waist', 83.2, 'progressa'],
    ['2026-12-10', 'body_fat', 14.5, 'progressa'],
  ]);
  assert.equal(all.entries[1].note, 'morning');
  assert.equal(all.entries[4].unit, '%');
  assert.deepEqual(all.latest.waist, { value: 83.2, unit: 'cm', date: '2026-12-10', source: 'progressa' });
  assert.deepEqual(all.latest.height, { value: 183, unit: 'cm', date: null, source: 'apple_health' });
  assert.equal(all.progressaIncluded, true);
});

test('body measurements filter by type and period and keep latest', () => {
  const recent = bodyMeasurements(data, rows, { range: '30d', types: ['waist'] }, now);
  assert.deepEqual(recent.entries.map((entry) => entry.value), [83.2]);
  assert.equal(recent.latest.weight.value, 79.2);
  const between = bodyMeasurements(data, rows, { from: '2026-11-01', to: '2026-11-30' }, now);
  assert.equal(between.count, 2);
  assert.equal(bodyMeasurements(data, rows, { limit: 1 }, now).entries[0].type, 'body_fat');
});

test('body measurements answer from Apple Health alone when Progressa is not linked', () => {
  const only = bodyMeasurements(data, null, {}, now);
  assert.equal(only.count, 2);
  assert.equal(only.progressaIncluded, false);
  assert.match(only.note, /not linked/);
});
