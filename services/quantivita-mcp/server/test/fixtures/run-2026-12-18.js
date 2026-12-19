// Synthetic stand-in for the 18 Dec 2026 run (workout 4A0AC44E-…): 5.01 km, km splits
// 7:02 / 7:10 / 7:55 / 7:30 / 7:20 and 8 walk breaks. Shaped like the app's sync payload
// (speed/HR samples ~10 s apart) but generated, so no real health data lives in the repo.

export const RUN_ID = '4A0AC44E-F387-4993-92C9-EEAF6A02BE09';
export const START = Date.parse('2026-12-18T09:39:10Z');
export const SPLIT_SECONDS = [422, 430, 475, 450, 440];
export const TOTAL_SECONDS = 2231;
// [offsetSeconds, durationSeconds]
export const WALKS = [[640, 60], [1050, 50], [1260, 70], [1520, 60], [1630, 30], [1750, 90], [1960, 50], [2140, 40]];
export const WALK_SPEED = 1.4;
export const RUN_SPEED = 2.6;
// A 5 s GPS dip below the threshold that must be folded back into the run.
export const BLIP_OFFSET = 305;

const at = (offset) => new Date(START + offset * 1000).toISOString().replace('.000Z', 'Z');
const walking = (offset) => WALKS.some(([from, length]) => offset >= from && offset < from + length);

export function runFixture() {
  const speedSamples = [];
  const heartRateSamples = [];
  for (let offset = 0; offset < TOTAL_SECONDS; offset += 10) {
    speedSamples.push({ time: at(offset), metersPerSecond: walking(offset) ? WALK_SPEED : RUN_SPEED });
    if (offset === BLIP_OFFSET - 5) speedSamples.push({ time: at(BLIP_OFFSET), metersPerSecond: 1.5 });
    const bpm = offset === 100 ? 170 : 140 + Math.floor(offset / 450) * 5;
    heartRateSamples.push({ time: at(offset), endTime: at(offset), bpm });
  }
  return {
    id: RUN_ID,
    title: 'Running',
    typeCode: 1,
    source: 'healthkit',
    startTime: at(0),
    workoutEndTime: at(TOTAL_SECONDS),
    durationMinutes: TOTAL_SECONDS / 60,
    elapsedDurationMinutes: TOTAL_SECONDS / 60,
    distanceMeters: 5008.5,
    elevationGainMeters: 17.9,
    hasRoute: true,
    averageHeartRate: 151.3,
    maxHeartRate: 170,
    splitMethod: 'gps-distance-active-time',
    kilometerSplits: SPLIT_SECONDS.map((durationSeconds) => ({ durationSeconds, distanceMeters: 1000 })),
    heartRateSamples,
    speedSamples,
  };
}
