import assert from 'node:assert/strict';
import test from 'node:test';
import { completedWorkout, exerciseType, strengthJSON, stravaExerciseTypes, uploadDescription, UnmappedExerciseError } from '../src/strava-sync.js';

const workout = {
  id:'health-1', source:'healthkit', startTime:'2026-01-01T12:00:00Z',
  durationMinutes:20, elapsedDurationMinutes:30, energyKcal:120, totalEnergyKcal:150,
  progressaDetails:{exercises:[{name:'Bench Press',sets:[
    {reps:10,weightKg:25,totalWeightKg:30,baseWeightKg:10,addedWeightKg:20},
    {reps:8,weightKg:20,baseWeightKg:10}, {reps:8,weightKg:20,baseWeightKg:10},
  ]}]},
  heartRateSamples:[{time:'2026-01-01T12:01:00Z',bpm:120},{time:'2026-01-01T11:59:00Z',bpm:70},
    {time:'2026-01-01T12:00:00Z',bpm:90},{time:'2026-01-01T12:31:00Z',bpm:80}],
};
test('strength JSON combines measured timing, energy, heart rate and all Progressa sets', () => {
  const json = strengthJSON(workout,3600);
  assert.equal(json.elapsed_time,1800);
  assert.equal(json.active_time,1200);
  assert.equal(json.total_calories,150);
  assert.equal(json.start_time,'2026-01-01T12:00:00.000Z');
  assert.equal(json.utc_offset,3600);
  assert.deepEqual(json.sets.map(s => s.weight),[30,20,20]);
  assert.deepEqual(json.sets.map(s => s.repetitions),[10,8,8]);
  assert.ok(json.sets.every(s => s.exercise_type === 'BENCH_PRESS_GENERIC' && !s.start_time));
  assert.deepEqual(json.streams,{time:[0,60],heartrate:[90,120]});
});
test('the redesign’s upload toggles can exclude sets or heart rate/calories without failing', () => {
  const noSets = strengthJSON(workout, 3600, {}, {includeExerciseSets: false});
  assert.deepEqual(noSets.sets, []);
  assert.equal(noSets.total_calories, 150);
  const noHeartRate = strengthJSON(workout, 3600, {}, {includeHeartRateAndCalories: false});
  assert.equal(noHeartRate.total_calories, undefined);
  assert.equal(noHeartRate.streams, undefined);
  assert.equal(noHeartRate.sets.length, 3);
});
test('upload description summarizes volume and the top set, or falls back when the toggle is off', () => {
  const withTotals = {...workout, progressaDetails: {...workout.progressaDetails, totalSets: 3, totalVolumeKg: 70}};
  const description = uploadDescription(withTotals, {});
  assert.match(description, /20 min · 3 sets · 70 kg volume/);
  assert.match(description, /Top set: Bench Press 30 kg × 10/);
  assert.match(description, /Logged with Quantivita$/);
  assert.equal(uploadDescription(withTotals, {includeDescriptionSummary: false}), 'Uploaded by Quantivita.');
});
test('unsupported names and malformed sets fail visibly instead of silently losing exercises', () => {
  assert.equal(exerciseType('Machine Leg Press'),'MACHINE_LEG_PRESS');
  assert.equal(exerciseType('My custom movement'),null);
  assert.throws(() => strengthJSON({...workout,progressaDetails:{exercises:[{name:'My custom movement',sets:[{reps:2}]}]}},0),/no exercise mapping/);
  assert.throws(() => strengthJSON({...workout,progressaDetails:{exercises:[]}},0),/No recorded/);
  assert.throws(() => strengthJSON(workout,undefined),/UTC offset/);
});
test('an unmapped exercise reports every unrecognized name at once, for a mapping prompt', () => {
  const twoUnknown = {...workout,progressaDetails:{exercises:[
    {name:'CINDY',sets:[{reps:2}]}, {name:'Bench Press',sets:[{reps:5}]}, {name:'dummble curl',sets:[{reps:8}]},
  ]}};
  try {
    strengthJSON(twoUnknown, 0);
    assert.fail('expected strengthJSON to throw');
  } catch (error) {
    assert.ok(error instanceof UnmappedExerciseError);
    assert.deepEqual(error.unmapped,['CINDY','dummble curl']);
  }
});
test('a per-account exercise override lets a previously-unmapped name resolve and upload', () => {
  const overrides = {DUMMBLE_CURL:'CURL_GENERIC'};
  assert.equal(exerciseType('dummble curl', overrides),'CURL_GENERIC');
  const json = strengthJSON({...workout,progressaDetails:{exercises:[{name:'dummble curl',sets:[{reps:8}]}]}},0,overrides);
  assert.deepEqual(json.sets,[{exercise_type:'CURL_GENERIC',repetitions:8}]);
});
test('the published Strava exercise list is sorted and non-empty, for a client-side picker', () => {
  const types = stravaExerciseTypes();
  assert.ok(types.length > 100);
  assert.deepEqual(types, [...types].sort());
});
test('only completed workouts qualify; explicit elapsed end wins over active duration', () => {
  assert.equal(completedWorkout(workout),true);
  assert.equal(completedWorkout({...workout,source:'progressa'}),false);
  assert.equal(completedWorkout({...workout,isInProgress:true}),false);
  assert.equal(completedWorkout({...workout,workoutEndTime:'2099-01-01T12:30:00Z'}),false);
  assert.equal(completedWorkout({...workout,startTime:'invalid'}),false);
  assert.equal(strengthJSON({...workout,workoutEndTime:'2026-01-01T12:40:00Z'},0).elapsed_time,2400);
});
test('missing metrics stay absent, including unknown weight', () => {
  const json = strengthJSON({...workout,heartRateSamples:[],totalEnergyKcal:0,energyKcal:0,
    progressaDetails:{exercises:[{name:'Push Up',sets:[{reps:10}]}]}},0);
  assert.equal(json.streams,undefined);
  assert.equal(json.total_calories,undefined);
  assert.equal(json.sets[0].weight,undefined);
});
