import assert from 'node:assert/strict';
import test from 'node:test';
import {
  findBestMatch, computeNormalizedPower, computeBestPowers, computeZoneMinutes,
  zoneDistributionToMinutes, computeDecoupling, isVirtualActivity, decodePolyline, StravaRateLimiter,
  activityDeviceName, needsDeviceNameRefresh,
} from '../src/strava-enrichment.js';

test('findBestMatch picks the activity closest in start time and elapsed time within tolerance', () => {
  const startEpoch = 1_700_000_000;
  const activities = [
    { id: 1, start_date: new Date((startEpoch - 500) * 1000).toISOString(), elapsed_time: 3600 },
    { id: 2, start_date: new Date(startEpoch * 1000).toISOString(), elapsed_time: 3600 },
    { id: 3, start_date: new Date((startEpoch + 60) * 1000).toISOString(), elapsed_time: 3550 },
  ];
  const match = findBestMatch(activities, startEpoch, 3600);
  assert.equal(match.id, 2);
});

test('findBestMatch returns null when nothing is within the start-time tolerance', () => {
  const startEpoch = 1_700_000_000;
  const activities = [{ id: 1, start_date: new Date((startEpoch + 500) * 1000).toISOString(), elapsed_time: 3600 }];
  assert.equal(findBestMatch(activities, startEpoch, 3600), null);
});

test('findBestMatch returns null when elapsed time is outside the 5% tolerance', () => {
  const startEpoch = 1_700_000_000;
  const activities = [{ id: 1, start_date: new Date(startEpoch * 1000).toISOString(), elapsed_time: 5000 }];
  assert.equal(findBestMatch(activities, startEpoch, 3600), null);
});

test('computeNormalizedPower is higher than the plain average for a variable effort', () => {
  const time = Array.from({ length: 600 }, (_, i) => i);
  const watts = time.map((t) => (Math.floor(t / 60) % 2 === 0 ? 100 : 400));
  const average = watts.reduce((a, b) => a + b, 0) / watts.length;
  const np = computeNormalizedPower(watts, time);
  assert.ok(np > average, `expected NP (${np}) > average (${average}) for a variable effort`);
});

test('computeNormalizedPower returns null with no samples', () => {
  assert.equal(computeNormalizedPower([], []), null);
});

test('computeBestPowers finds the best sustained average for each window', () => {
  const time = Array.from({ length: 120 }, (_, i) => i);
  const watts = time.map((t) => (t >= 10 && t < 15 ? 500 : 100));
  const best = computeBestPowers(watts, time, [5, 60]);
  assert.equal(best['5'], 500);
  assert.ok(best['60'] < 500);
});

test('computeZoneMinutes buckets duration-weighted time by ascending bounds', () => {
  const time = [0, 60, 120, 180];
  const values = [100, 100, 160, 160];
  const minutes = computeZoneMinutes(values, time, [120, 150, 180]);
  assert.equal(minutes[1], 1);
  assert.equal(minutes[3], 2);
});

test('zoneDistributionToMinutes converts Strava seconds buckets to minutes', () => {
  const minutes = zoneDistributionToMinutes([{ time: 600 }, { time: 1200 }]);
  assert.equal(minutes[1], 10);
  assert.equal(minutes[2], 20);
});

test('zoneDistributionToMinutes returns null when there are no buckets', () => {
  assert.equal(zoneDistributionToMinutes(undefined), null);
  assert.equal(zoneDistributionToMinutes([]), null);
});

test('computeDecoupling detects upward HR drift relative to power over a long ride', () => {
  const durationSeconds = 50 * 60;
  const time = Array.from({ length: durationSeconds }, (_, i) => i);
  const watts = time.map(() => 200);
  const heartrate = time.map((t) => (t < durationSeconds / 2 ? 140 : 150));
  const decoupling = computeDecoupling(watts, heartrate, time);
  assert.ok(decoupling > 0, `expected positive decoupling, got ${decoupling}`);
});

test('computeDecoupling returns null for rides under 45 minutes', () => {
  const time = Array.from({ length: 1000 }, (_, i) => i);
  const watts = time.map(() => 200);
  const heartrate = time.map(() => 140);
  assert.equal(computeDecoupling(watts, heartrate, time), null);
});

test('isVirtualActivity recognizes VirtualRide sport type and the trainer flag', () => {
  assert.equal(isVirtualActivity({ sport_type: 'VirtualRide', trainer: false }), true);
  assert.equal(isVirtualActivity({ sport_type: 'Ride', trainer: true }), true);
  assert.equal(isVirtualActivity({ sport_type: 'Ride', trainer: false }), false);
});

test('decodePolyline decodes Google/Strava\'s encoded-polyline example', () => {
  const coordinates = decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
  assert.deepEqual(coordinates, [[38.5, -120.2], [40.7, -120.95], [43.252, -126.453]]);
});

test('decodePolyline returns null for missing or empty input', () => {
  assert.equal(decodePolyline(undefined), null);
  assert.equal(decodePolyline(null), null);
  assert.equal(decodePolyline(''), null);
});

test('StravaRateLimiter backs off on 429 using Retry-After and succeeds on the next attempt', async () => {
  const limiter = new StravaRateLimiter();
  let calls = 0;
  const responses = [
    { status: 429, headers: new Map([['retry-after', '0']]) },
    { status: 200, ok: true, headers: new Map(), json: async () => ({ ok: true }) },
  ];
  const fetchImpl = async () => {
    const response = responses[calls];
    calls += 1;
    return { ...response, headers: { get: (key) => response.headers.get(key) || null } };
  };
  const { fetchStravaJson } = await import('../src/strava-enrichment.js');
  const result = await fetchStravaJson(limiter, fetchImpl, 'http://example.invalid', {});
  assert.deepEqual(result, { ok: true });
  assert.equal(calls, 2);
});

test('activityDeviceName keeps Strava device_name and recognises Vitaride uploads', () => {
  assert.equal(activityDeviceName({ device_name: 'Zwift', name: 'x · Vitaride' }), 'Zwift');
  assert.equal(activityDeviceName({ name: 'Mont Ventoux · Vitaride' }), 'Vitaride');
  assert.equal(activityDeviceName({ name: 'Evening ride', description: 'Gereden met Vitaride – a product by Quantivita' }), 'Vitaride');
  assert.equal(activityDeviceName({ name: 'Evening ride' }), null);
});

test('needsDeviceNameRefresh only flags unnamed virtual rides cached before the name was derived', () => {
  assert.equal(needsDeviceNameRefresh({ detail: { sportType: 'VirtualRide', deviceName: null } }), true);
  assert.equal(needsDeviceNameRefresh({ detail: { sportType: 'VirtualRide', deviceName: null }, deviceNameVersion: 1 }), false);
  assert.equal(needsDeviceNameRefresh({ detail: { sportType: 'VirtualRide', deviceName: 'Zwift' } }), false);
  assert.equal(needsDeviceNameRefresh({ detail: { sportType: 'Ride', deviceName: null } }), false);
});
