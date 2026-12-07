// Phase 4 of the Quantivita/Progressa shared-DB merge (see docs/progressa-integration.md).
// Reads every ${QUANTIVITA_DATA_DIR}/*.json file and emits a migration plan WITHOUT
// writing anywhere — no database connection is made. Safe to run against a production
// data directory read-only; never run the plan it produces without explicit user approval.
import { readdir, readFile } from 'node:fs/promises';
import path from 'node:path';

export async function buildMigrationPlan({ dataDir }) {
  const accounts = await readAccountsRegistry(dataDir);
  const accountIds = await listAccountIds(dataDir);
  const accountPlans = [];

  for (const accountId of accountIds) {
    const registryEntry = accounts[accountId] || null;
    const progressaUserId = registryEntry?.progressa?.userId || null;
    const linked = Boolean(progressaUserId);

    const data = await readAccountFile(dataDir, accountId);
    const workouts = Array.isArray(data?.workouts) ? data.workouts : [];
    const daily = Array.isArray(data?.daily) ? data.daily : [];

    const seenWorkoutIds = new Map();
    let nativeProgressa = 0;
    let flaggedForMergeLab = 0;
    const duplicateWorkoutIds = [];
    const toMigrateWorkouts = [];

    for (const workout of [...workouts].sort((a, b) => String(a.id).localeCompare(String(b.id)))) {
      const id = String(workout?.id ?? '');
      if (!id) continue;
      if (seenWorkoutIds.has(id)) {
        duplicateWorkoutIds.push(id);
        continue;
      }
      seenWorkoutIds.set(id, true);

      if (workout.source === 'progressa') {
        nativeProgressa += 1;
        continue;
      }
      if (workout.merge || (workout.duplicateSources?.length || 0) > 1) {
        flaggedForMergeLab += 1;
        continue;
      }
      if (!linked) continue;

      toMigrateWorkouts.push({
        quantivitaWorkoutId: id,
        title: workout.title ?? null,
        startTime: workout.startTime ?? null,
        endTime: workout.endTime ?? null,
        durationMinutes: workout.durationMinutes ?? null,
        energyKcal: workout.energyKcal ?? null,
        distanceMeters: workout.distanceMeters ?? null,
        averageHeartRate: workout.averageHeartRate ?? null,
        maxHeartRate: workout.maxHeartRate ?? null,
        typeCode: workout.typeCode ?? null,
        notes: workout.notes ?? null,
        target: {
          workoutsRow: {
            quantivita_account_id: accountId,
            quantivita_workout_id: id,
            title: workout.title ?? 'Workout',
            start_time: workout.startTime ?? null,
            end_time: workout.endTime ?? null,
            source: 'quantivita',
          },
          workoutHealthMetadataRow: {
            activity_type: workout.typeCode != null ? String(workout.typeCode) : null,
            duration_secs: workout.durationMinutes != null ? Math.round(Number(workout.durationMinutes) * 60) : null,
            calories: workout.energyKcal ?? null,
            avg_heart_rate: workout.averageHeartRate ?? null,
            max_heart_rate: workout.maxHeartRate ?? null,
            distance_m: workout.distanceMeters ?? null,
          },
        },
      });
    }

    const toMigrateDaily = linked
      ? [...daily]
          .filter((day) => day?.date)
          .sort((a, b) => String(a.date).localeCompare(String(b.date)))
          .map((day) => ({
            date: day.date,
            target: {
              healthDailyEntriesRow: {
                quantivita_account_id: accountId,
                date: day.date,
                steps: day.steps ?? null,
                active_energy_kcal: day.activeEnergyKcal ?? null,
                basal_energy_kcal: day.basalEnergyKcal ?? null,
                dietary_energy_kcal: day.dietaryEnergyKcal ?? null,
                resting_heart_bpm: day.restingHeartBpm ?? null,
                max_heart_bpm: day.maxHeartBpm ?? null,
                hrv_ms: day.hrvMs ?? null,
                respiratory_rate: day.respiratoryRate ?? null,
                oxygen_saturation: day.oxygenSaturation ?? null,
                vo2_max: day.vo2Max ?? null,
                body_mass_kg: day.bodyMassKg ?? null,
                sleep_minutes: day.sleepMinutes ?? null,
                wrist_temperature_c: day.wristTemperatureC ?? null,
                body_temperature_c: day.bodyTemperatureC ?? null,
              },
            },
          }))
      : [];

    accountPlans.push({
      accountId,
      linked,
      progressaUserId,
      skippedReason: linked ? null : 'account not linked to Progressa; shared-DB write path requires a link first',
      workouts: {
        total: workouts.length,
        nativeProgressa,
        flaggedForMergeLab,
        duplicateWorkoutIds,
        toMigrateCount: toMigrateWorkouts.length,
        toMigrate: toMigrateWorkouts,
      },
      daily: {
        total: daily.length,
        toMigrateCount: toMigrateDaily.length,
        toMigrate: toMigrateDaily,
      },
    });
  }

  accountPlans.sort((a, b) => a.accountId.localeCompare(b.accountId));

  const summary = {
    accountsTotal: accountPlans.length,
    accountsLinked: accountPlans.filter((a) => a.linked).length,
    accountsUnlinked: accountPlans.filter((a) => !a.linked).length,
    workoutsToMigrate: accountPlans.reduce((sum, a) => sum + a.workouts.toMigrateCount, 0),
    workoutsSkippedNativeProgressa: accountPlans.reduce((sum, a) => sum + a.workouts.nativeProgressa, 0),
    workoutsFlaggedForMergeLab: accountPlans.reduce((sum, a) => sum + a.workouts.flaggedForMergeLab, 0),
    duplicateWorkoutIdsFound: accountPlans.reduce((sum, a) => sum + a.workouts.duplicateWorkoutIds.length, 0),
    dailyRowsToMigrate: accountPlans.reduce((sum, a) => sum + a.daily.toMigrateCount, 0),
  };

  return { generatedAt: new Date().toISOString(), dryRun: true, summary, accounts: accountPlans };
}

async function readAccountsRegistry(dataDir) {
  try {
    return JSON.parse(await readFile(path.join(dataDir, 'accounts.json'), 'utf8'));
  } catch {
    return {};
  }
}

async function listAccountIds(dataDir) {
  let entries;
  try {
    entries = await readdir(dataDir);
  } catch {
    return [];
  }
  return entries
    .filter((name) => name.endsWith('.json'))
    .filter((name) => name !== 'accounts.json')
    .filter((name) => !name.endsWith('.merges.json'))
    .filter((name) => !name.endsWith('.strava-uploads.json'))
    .map((name) => name.slice(0, -'.json'.length))
    .sort();
}

async function readAccountFile(dataDir, accountId) {
  try {
    return JSON.parse(await readFile(path.join(dataDir, `${accountId}.json`), 'utf8'));
  } catch {
    return null;
  }
}

async function main() {
  const args = process.argv.slice(2);
  const dataDirArg = argValue(args, '--data-dir');
  const outArg = argValue(args, '--out');
  const dataDir = dataDirArg || process.env.QUANTIVITA_DATA_DIR;
  if (!dataDir) {
    console.error('Usage: node scripts/dry-run-shared-db-migration.js --data-dir <path> [--out <path>]');
    console.error('(or set QUANTIVITA_DATA_DIR). Read-only: makes no database connection, writes nothing.');
    process.exitCode = 1;
    return;
  }

  const plan = await buildMigrationPlan({ dataDir });
  const json = `${JSON.stringify(plan, null, 2)}\n`;

  if (outArg) {
    await (await import('node:fs/promises')).writeFile(outArg, json);
    console.error(`Wrote dry-run plan to ${outArg}`);
  } else {
    process.stdout.write(json);
  }
  console.error(
    `Summary: ${plan.summary.accountsLinked}/${plan.summary.accountsTotal} accounts linked, ` +
      `${plan.summary.workoutsToMigrate} workouts to migrate, ${plan.summary.dailyRowsToMigrate} daily rows to migrate, ` +
      `${plan.summary.workoutsFlaggedForMergeLab} flagged for Merge Lab (not migrated), ` +
      `${plan.summary.duplicateWorkoutIdsFound} duplicate workout ids found in source JSON.`,
  );
}

function argValue(args, name) {
  const index = args.indexOf(name);
  return index === -1 ? null : args[index + 1];
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main();
}
