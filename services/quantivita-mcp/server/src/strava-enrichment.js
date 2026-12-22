import { readFile, rename, writeFile } from 'node:fs/promises';
import path from 'node:path';

const MATCH_START_TOLERANCE_SECONDS = 120;
const BEST_POWER_WINDOWS_SECONDS = [5, 60, 300, 1200, 3600];
const DECOUPLING_MIN_DURATION_SECONDS = 45 * 60;

export function enrichmentCacheFile(dataDir, safeAccountId) {
  return path.join(dataDir, `${safeAccountId}.strava-enrichment.json`);
}

export async function readEnrichmentCache(dataDir, safeAccountId) {
  try {
    const parsed = JSON.parse(await readFile(enrichmentCacheFile(dataDir, safeAccountId), 'utf8'));
    return { links: parsed.links || {}, activities: parsed.activities || {}, athlete: parsed.athlete || null };
  } catch {
    return { links: {}, activities: {}, athlete: null };
  }
}

/// Atomic (temp file + rename): a reader never sees a half-written file, which it would parse
/// as an empty cache — and a writer working from that empty copy would wipe every link.
export async function writeEnrichmentCache(dataDir, safeAccountId, cache) {
  const file = enrichmentCacheFile(dataDir, safeAccountId);
  const temp = `${file}.${process.pid}.${Date.now()}.tmp`;
  await writeFile(temp, `${JSON.stringify(cache, null, 2)}\n`);
  await rename(temp, file);
}

/// Strava doesn't filter by elapsed time, so the caller narrows with `after`/`before`
/// (±2h around the HealthKit workout's span) before this picks the closest candidate.
export function findBestMatch(activities, startEpochSeconds, elapsedSeconds) {
  const tolerance = Math.max(elapsedSeconds * 0.05, 1);
  let best = null;
  for (const activity of Array.isArray(activities) ? activities : []) {
    const activityStart = Date.parse(activity?.start_date) / 1000;
    if (!Number.isFinite(activityStart)) continue;
    const startDiff = Math.abs(activityStart - startEpochSeconds);
    if (startDiff > MATCH_START_TOLERANCE_SECONDS) continue;
    const elapsedDiff = Math.abs(Number(activity.elapsed_time || 0) - elapsedSeconds);
    if (elapsedDiff > tolerance) continue;
    const score = startDiff + elapsedDiff;
    if (!best || score < best.score) best = { activity, score };
  }
  return best ? best.activity : null;
}

const RUN_SPORT_TYPES = new Set(['Run', 'TrailRun', 'VirtualRun']);
const RUN_DISTANCE_TOLERANCE = 0.03;

/// For runs recorded on the Watch (not written by Strava): a Strava run starting within 2 min
/// whose distance is within 3%. Elapsed time is not compared — auto-pause differs per device.
export function findRunMatch(activities, startEpochSeconds, distanceMeters) {
  if (!(distanceMeters > 0)) return null;
  let best = null;
  for (const activity of Array.isArray(activities) ? activities : []) {
    if (!RUN_SPORT_TYPES.has(activity?.sport_type || activity?.type)) continue;
    const activityStart = Date.parse(activity?.start_date) / 1000;
    if (!Number.isFinite(activityStart)) continue;
    const startDiff = Math.abs(activityStart - startEpochSeconds);
    if (startDiff > MATCH_START_TOLERANCE_SECONDS) continue;
    const distanceDiff = Math.abs(Number(activity.distance || 0) - distanceMeters) / distanceMeters;
    if (distanceDiff > RUN_DISTANCE_TOLERANCE) continue;
    const score = startDiff / MATCH_START_TOLERANCE_SECONDS + distanceDiff / RUN_DISTANCE_TOLERANCE;
    if (!best || score < best.score) best = { activity, score };
  }
  return best ? best.activity : null;
}

/// 30s rolling average of watts, raised to the 4th power, averaged, 4th-rooted — the
/// standard Normalized Power algorithm (Coggan). Returns null when there's less than
/// one rolling window of (irregularly-spaced) samples to work with.
export function computeNormalizedPower(watts, timeSeconds) {
  const rolling = rollingAverage(watts, timeSeconds, 30);
  if (rolling.length === 0) return null;
  const meanFourth = rolling.reduce((sum, value) => sum + value ** 4, 0) / rolling.length;
  return meanFourth ** 0.25;
}

/// Index-based rolling average: the stream's own sampling rate (inferred from its time
/// values, which may have gaps during pauses) picks how many samples make up
/// `windowSeconds` of real time, so a 30s NP window is ~30 samples at Strava's usual ~1Hz.
function rollingAverage(values, timeSeconds, windowSeconds) {
  if (!Array.isArray(values) || !Array.isArray(timeSeconds) || values.length !== timeSeconds.length || values.length === 0) return [];
  const span = timeSeconds[timeSeconds.length - 1] - timeSeconds[0];
  const interval = values.length > 1 && span > 0 ? span / (values.length - 1) : 1;
  const windowSize = Math.max(1, Math.round(windowSeconds / interval));
  if (values.length < windowSize) return [];
  const result = [];
  let sum = 0;
  for (let i = 0; i < values.length; i++) {
    sum += Number(values[i]) || 0;
    if (i >= windowSize) sum -= Number(values[i - windowSize]) || 0;
    if (i >= windowSize - 1) result.push(sum / windowSize);
  }
  return result;
}

/// Best average power sustained over each window (seconds), e.g. 5s/1m/5m/20m/60m.
export function computeBestPowers(watts, timeSeconds, windowsSeconds = BEST_POWER_WINDOWS_SECONDS) {
  if (!Array.isArray(watts) || !Array.isArray(timeSeconds) || watts.length !== timeSeconds.length || watts.length === 0) return null;
  const result = {};
  for (const window of windowsSeconds) {
    const rolling = rollingAverage(watts, timeSeconds, window);
    result[String(window)] = rolling.length ? Math.max(...rolling) : null;
  }
  return result;
}

/// Minutes spent in each zone, given ascending upper bounds (last bound covers "and above").
export function computeZoneMinutes(values, timeSeconds, zoneUpperBounds) {
  if (!Array.isArray(values) || !Array.isArray(timeSeconds) || values.length !== timeSeconds.length || values.length < 2) return null;
  const minutesByZone = {};
  for (let i = 1; i < values.length; i++) {
    const dt = (Number(timeSeconds[i]) - Number(timeSeconds[i - 1])) / 60;
    if (!(dt > 0)) continue;
    const value = Number(values[i]);
    if (!Number.isFinite(value)) continue;
    const zone = zoneUpperBounds.findIndex((bound) => value <= bound);
    const index = zone === -1 ? zoneUpperBounds.length - 1 : zone;
    minutesByZone[index + 1] = (minutesByZone[index + 1] || 0) + dt;
  }
  return minutesByZone;
}

/// Strava's own zone distribution (seconds per bucket) from GET .../zones, converted to
/// the same {zoneNumber: minutes} shape computeZoneMinutes produces, when present.
export function zoneDistributionToMinutes(distributionBuckets) {
  if (!Array.isArray(distributionBuckets) || distributionBuckets.length === 0) return null;
  const minutesByZone = {};
  distributionBuckets.forEach((bucket, index) => {
    minutesByZone[index + 1] = Number(bucket.time || 0) / 60;
  });
  return minutesByZone;
}

/// Aerobic-drift check for rides/runs over 45 min: the % change in the power:HR (or
/// pace:HR) ratio between the first and second half. Positive = HR drifted up relative
/// to output. Returns null when the activity is too short or data is missing.
export function computeDecoupling(primarySeries, heartRateSeries, timeSeconds) {
  if (!Array.isArray(primarySeries) || !Array.isArray(heartRateSeries) || !Array.isArray(timeSeconds)) return null;
  if (primarySeries.length !== heartRateSeries.length || primarySeries.length !== timeSeconds.length || primarySeries.length < 2) return null;
  const totalDuration = timeSeconds[timeSeconds.length - 1] - timeSeconds[0];
  if (totalDuration < DECOUPLING_MIN_DURATION_SECONDS) return null;
  const midpoint = timeSeconds[0] + totalDuration / 2;
  const splitIndex = timeSeconds.findIndex((t) => t >= midpoint);
  if (splitIndex <= 0 || splitIndex >= primarySeries.length - 1) return null;
  const firstHalfRatio = averageRatio(primarySeries.slice(0, splitIndex), heartRateSeries.slice(0, splitIndex));
  const secondHalfRatio = averageRatio(primarySeries.slice(splitIndex), heartRateSeries.slice(splitIndex));
  if (firstHalfRatio === null || secondHalfRatio === null || firstHalfRatio === 0) return null;
  return ((firstHalfRatio - secondHalfRatio) / firstHalfRatio) * 100;
}

function averageRatio(primary, heartRate) {
  let sumPrimary = 0;
  let sumHeartRate = 0;
  let count = 0;
  for (let i = 0; i < primary.length; i++) {
    const p = Number(primary[i]);
    const h = Number(heartRate[i]);
    if (!Number.isFinite(p) || !Number.isFinite(h) || h <= 0) continue;
    sumPrimary += p;
    sumHeartRate += h;
    count += 1;
  }
  if (count === 0 || sumHeartRate === 0) return null;
  return sumPrimary / count / (sumHeartRate / count);
}

/**
 * The app or device that recorded the activity. Strava fills device_name from known FIT
 * manufacturers (Zwift, Garmin…); Vitaride writes FIT files as a development manufacturer,
 * so Strava leaves it empty there — Vitaride is recognised by the name/description it uploads
 * with ("… · Vitaride", "Gereden met Vitaride…").
 */
export function activityDeviceName(detail) {
  if (detail?.device_name) return detail.device_name;
  const text = `${detail?.name || ''} ${detail?.description || ''}`;
  return /vitaride/i.test(text) ? 'Vitaride' : null;
}

/** Bumped when the derived device name changes, so older cached records get refetched. */
export const DEVICE_NAME_VERSION = 1;

/** A cached virtual ride without a device name, stored before Vitaride was recognised. */
export function needsDeviceNameRefresh(record) {
  const detail = record?.detail;
  if (!detail || detail.deviceName) return false;
  const virtual = detail.sportType === 'VirtualRide' || detail.trainer === true;
  return virtual && Number(record.deviceNameVersion || 0) < DEVICE_NAME_VERSION;
}

export function isVirtualActivity(detail) {
  return detail?.sport_type === 'VirtualRide' || detail?.trainer === true;
}

/// Decodes Strava/Google's encoded-polyline format (signed-varint lat/lng deltas at 1e-5
/// precision) into [lat, lon] pairs. Zwift and other trainer apps still generate a route
/// this way, so a virtual activity's map usually isn't empty — just never fetched. Returns
/// null for missing/empty input, like the other optional computed fields here.
export function decodePolyline(encoded) {
  if (typeof encoded !== 'string' || encoded.length === 0) return null;
  const coordinates = [];
  let index = 0;
  let lat = 0;
  let lng = 0;
  while (index < encoded.length) {
    let shift = 0;
    let result = 0;
    let byte;
    do {
      byte = encoded.charCodeAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20);
    lat += (result & 1) ? ~(result >> 1) : (result >> 1);

    shift = 0;
    result = 0;
    do {
      byte = encoded.charCodeAt(index) - 63;
      index += 1;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20);
    lng += (result & 1) ? ~(result >> 1) : (result >> 1);

    coordinates.push([lat / 1e5, lng / 1e5]);
  }
  return coordinates.length > 0 ? coordinates : null;
}

export function computeFromStreams(detail, streams) {
  const watts = streams?.watts?.data;
  const time = streams?.time?.data;
  const heartrate = streams?.heartrate?.data;
  const hasPowerSeries = Array.isArray(watts) && Array.isArray(time) && watts.length === time.length && watts.length > 0;
  const normalizedPower = hasPowerSeries ? computeNormalizedPower(watts, time) : null;
  const bestPowers = hasPowerSeries ? computeBestPowers(watts, time) : null;
  const decouplingPercent = hasPowerSeries && Array.isArray(heartrate) ? computeDecoupling(watts, heartrate, time) : null;
  return {
    isVirtual: isVirtualActivity(detail),
    hasPowerMeter: detail?.device_watts === true,
    deviceName: activityDeviceName(detail),
    normalizedPowerWatts: normalizedPower,
    bestPowerWatts: bestPowers,
    decouplingPercent,
    variabilityIndex: normalizedPower && detail?.average_watts ? normalizedPower / detail.average_watts : null,
  };
}

export function buildZoneMinutes(zones) {
  const powerZones = Array.isArray(zones) ? zones.find((zone) => zone.type === 'power') : null;
  const heartRateZones = Array.isArray(zones) ? zones.find((zone) => zone.type === 'heartrate') : null;
  return {
    powerZoneMinutes: zoneDistributionToMinutes(powerZones?.distribution_buckets),
    heartRateZoneMinutes: zoneDistributionToMinutes(heartRateZones?.distribution_buckets),
  };
}

/// Serializes Strava calls through a single queue (Strava has no per-account limit, it's
/// per application) and backs off on 429 using the Retry-After header, or an exponential
/// fallback when absent — never hammering the API while a block is in effect.
export class StravaRateLimiter {
  constructor() {
    this.queue = [];
    this.draining = false;
    this.blockedUntilMs = 0;
    this.usage = { shortUsage: null, shortLimit: null, dailyUsage: null, dailyLimit: null };
  }

  schedule(task) {
    return new Promise((resolve, reject) => {
      this.queue.push({ task, resolve, reject });
      this._drain();
    });
  }

  async _drain() {
    if (this.draining) return;
    this.draining = true;
    while (this.queue.length > 0) {
      const { task, resolve, reject } = this.queue.shift();
      try {
        resolve(await this._runWithBackoff(task));
      } catch (error) {
        reject(error);
      }
    }
    this.draining = false;
  }

  async _runWithBackoff(task) {
    for (let attempt = 0; attempt < 5; attempt++) {
      const waitMs = this.blockedUntilMs - Date.now();
      if (waitMs > 0) await sleep(waitMs);
      const response = await task();
      this.recordHeaders(response.headers);
      if (response.status !== 429) return response;
      const retryAfterSeconds = Number(response.headers.get('retry-after'));
      const backoffMs = Number.isFinite(retryAfterSeconds) && retryAfterSeconds > 0
        ? retryAfterSeconds * 1000
        : 2 ** attempt * 1000;
      this.blockedUntilMs = Math.max(this.blockedUntilMs, Date.now() + backoffMs);
    }
    throw new Error('Strava rate limit: retries exhausted');
  }

  recordHeaders(headers) {
    const usage = headers?.get?.('x-ratelimit-usage');
    const limit = headers?.get?.('x-ratelimit-limit');
    if (usage) {
      const [shortUsage, dailyUsage] = usage.split(',').map(Number);
      this.usage.shortUsage = shortUsage;
      this.usage.dailyUsage = dailyUsage;
    }
    if (limit) {
      const [shortLimit, dailyLimit] = limit.split(',').map(Number);
      this.usage.shortLimit = shortLimit;
      this.usage.dailyLimit = dailyLimit;
    }
  }
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

export async function fetchStravaJson(rateLimiter, fetchImpl, url, options) {
  return rateLimiter.schedule(async () => {
    const response = await fetchImpl(url, options);
    if (response.status === 429) return response;
    if (!response.ok) {
      const body = await response.text().catch(() => '');
      throw new Error(`Strava request failed (${response.status}): ${body}`);
    }
    response.json = await response.json();
    return response;
  }).then((response) => response.json);
}

export async function fetchAndBuildEnrichment(rateLimiter, fetchImpl, stravaApiBaseUrl, accessToken, activityId) {
  const authHeaders = { headers: { authorization: `Bearer ${accessToken}` } };
  const detail = await fetchStravaJson(
    rateLimiter, fetchImpl, new URL(`/api/v3/activities/${activityId}`, stravaApiBaseUrl), authHeaders,
  );
  const streamKeys = 'time,watts,heartrate,cadence,velocity_smooth,distance,altitude,grade_smooth,moving,temp';
  const streams = await fetchStravaJson(
    rateLimiter, fetchImpl,
    new URL(`/api/v3/activities/${activityId}/streams?keys=${streamKeys}&key_by_type=true`, stravaApiBaseUrl),
    authHeaders,
  ).catch(() => null);
  const zones = await fetchStravaJson(
    rateLimiter, fetchImpl, new URL(`/api/v3/activities/${activityId}/zones`, stravaApiBaseUrl), authHeaders,
  ).catch(() => null);
  const computed = { ...computeFromStreams(detail, streams), ...buildZoneMinutes(zones) };
  return {
    detail: pickDetailFields(detail),
    streams: streams ? pickStreamFields(streams) : null,
    computed,
    fetchedAt: new Date().toISOString(),
    deviceNameVersion: DEVICE_NAME_VERSION,
  };
}

function pickDetailFields(detail) {
  return {
    id: detail?.id,
    sportType: detail?.sport_type,
    type: detail?.type,
    trainer: detail?.trainer === true,
    deviceName: activityDeviceName(detail),
    deviceWatts: detail?.device_watts === true,
    averageWatts: detail?.average_watts ?? null,
    weightedAverageWatts: detail?.weighted_average_watts ?? null,
    maxWatts: detail?.max_watts ?? null,
    kilojoules: detail?.kilojoules ?? null,
    averageHeartrate: detail?.average_heartrate ?? null,
    maxHeartrate: detail?.max_heartrate ?? null,
    averageCadence: detail?.average_cadence ?? null,
    sufferScore: detail?.suffer_score ?? null,
    distanceMeters: detail?.distance ?? null,
    movingTimeSeconds: detail?.moving_time ?? null,
    elapsedTimeSeconds: detail?.elapsed_time ?? null,
    totalElevationGainMeters: detail?.total_elevation_gain ?? null,
    mapPolyline: decodePolyline(detail?.map?.polyline ?? detail?.map?.summary_polyline),
  };
}

function pickStreamFields(streams) {
  const pick = (key) => (streams?.[key]?.data ? { data: streams[key].data } : null);
  return {
    time: pick('time'), watts: pick('watts'), heartrate: pick('heartrate'), cadence: pick('cadence'),
    velocitySmooth: pick('velocity_smooth'), distance: pick('distance'), altitude: pick('altitude'),
    gradeSmooth: pick('grade_smooth'), moving: pick('moving'), temp: pick('temp'),
  };
}
