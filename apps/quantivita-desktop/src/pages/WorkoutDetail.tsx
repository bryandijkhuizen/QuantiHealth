import { useMemo } from 'react'
import { Link, useParams } from 'react-router-dom'
import { AppLayout } from '../components/layout/AppLayout'
import { Card } from '../components/widgets/Card'
import { UnavailableNote } from '../components/widgets/UnavailableNote'
import {
  estimatedOneRepMax,
  formatDurationMinutes,
  formatWorkoutDateTime,
  isStrengthWorkout,
  restSecondsBeforeSets,
  sortedWorkouts,
  splitsOf,
  useHealthData,
  volumeByMuscleGroup,
  workoutDistanceKm,
  workoutEnergyKcal,
  workoutPaceMinPerKm,
  workoutSourceLabel,
  workoutTitle,
  workoutTypeLabel,
} from '../lib/health'
import type { ProgressaExercise } from '../lib/types'
import styles from './WorkoutDetail.module.css'

function formatRest(seconds: number | null): string {
  if (seconds == null) return '—'
  const minutes = Math.floor(seconds / 60)
  const remaining = seconds % 60
  return minutes > 0 ? `${minutes}m ${remaining}s` : `${remaining}s`
}

function ExerciseCard({ exercise }: { exercise: ProgressaExercise }) {
  const rest = restSecondsBeforeSets(exercise.sets)
  const bestOneRepMax = Math.max(
    0,
    ...exercise.sets.map((set) => (set.weightKg != null && set.reps ? estimatedOneRepMax(set.weightKg, set.reps) : 0)),
  )

  return (
    <div className={styles.exerciseBlock}>
      <div className={styles.exerciseHeader}>
        <span className={styles.exerciseName}>{exercise.name}</span>
        <span className={styles.exerciseMeta}>
          {exercise.muscleGroup ? `${exercise.muscleGroup} · ` : ''}
          {exercise.sets.length} sets
          {bestOneRepMax > 0 ? ` · est. 1RM ${Math.round(bestOneRepMax)} kg` : ''}
        </span>
      </div>
      <table className={styles.table}>
        <thead>
          <tr>
            <th>Set</th>
            <th>Weight</th>
            <th>Reps</th>
            <th>RIR</th>
            <th>Rest before</th>
          </tr>
        </thead>
        <tbody>
          {exercise.sets.map((set, index) => (
            <tr key={index}>
              <td>{index + 1}{set.isWarmup ? ' (warm-up)' : ''}</td>
              <td className="qv-numeral">{set.weightKg != null ? `${set.weightKg} kg` : '—'}</td>
              <td className="qv-numeral">{set.reps ?? '—'}</td>
              <td className="qv-numeral">{set.rir ?? '—'}</td>
              <td className="qv-numeral">{formatRest(rest[index])}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

export function WorkoutDetailPage() {
  const { id } = useParams<{ id: string }>()
  const { health, error } = useHealthData()

  const workout = useMemo(() => sortedWorkouts(health?.workouts).find((candidate) => candidate.id === id) ?? null, [health, id])

  if (error) {
    return (
      <AppLayout title="Workout">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Workout">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  if (!workout) {
    return (
      <AppLayout title="Workout">
        <Link to="/workouts" className={styles.back}>
          ← Back to workouts
        </Link>
        <div className={styles.state}>This workout could not be found.</div>
      </AppLayout>
    )
  }

  const distanceKm = workoutDistanceKm(workout)
  const pace = workoutPaceMinPerKm(workout)
  const energy = workoutEnergyKcal(workout)
  const strength = isStrengthWorkout(workout)
  const splits = splitsOf(workout)
  const provenance = workout.merge?.sources ?? workout.duplicateSources ?? []
  const muscleVolumes = strength ? volumeByMuscleGroup(workout) : []

  return (
    <AppLayout title={workoutTitle(workout)} subtitle={formatWorkoutDateTime(workout)}>
      <Link to="/workouts" className={styles.back}>
        ← Back to workouts
      </Link>

      <Card>
        <span className={styles.sourceBadge}>{workoutSourceLabel(workout)}</span>
        <span className={styles.sectionTitle}>General</span>
        <div className={styles.statGrid}>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Type</span>
            <span className={styles.statValue}>{workoutTypeLabel(workout)}</span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Active duration</span>
            <span className={`${styles.statValue} qv-numeral`}>{formatDurationMinutes(workout.durationMinutes)}</span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Elapsed time</span>
            <span className={`${styles.statValue} qv-numeral`}>
              {workout.elapsedDurationMinutes != null ? formatDurationMinutes(workout.elapsedDurationMinutes) : formatDurationMinutes(workout.durationMinutes)}
            </span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Active calories</span>
            <span className={`${styles.statValue} qv-numeral`}>{energy != null ? `${Math.round(energy)} kcal` : '—'}</span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Total calories</span>
            <span className={`${styles.statValue} qv-numeral`}>
              {workout.totalEnergyKcal != null ? `${Math.round(workout.totalEnergyKcal)} kcal` : 'Same as active'}
            </span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Avg. heart rate</span>
            <span className={`${styles.statValue} qv-numeral`}>{workout.averageHeartRate != null ? `${Math.round(workout.averageHeartRate)} bpm` : '—'}</span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Max heart rate</span>
            <span className={`${styles.statValue} qv-numeral`}>{workout.maxHeartRate != null ? `${Math.round(workout.maxHeartRate)} bpm` : '—'}</span>
          </div>
          <div className={styles.stat}>
            <span className={styles.statLabel}>Data source</span>
            <span className={styles.statValue}>{workoutSourceLabel(workout)}</span>
          </div>
        </div>
        {provenance.length > 1 ? (
          <span className={styles.note}>Combines {provenance.length} source records: {provenance.map((item) => item.sourceName).join(', ')}.</span>
        ) : null}
        {workout.metricsNote ? <span className={styles.note}>{workout.metricsNote}</span> : null}
      </Card>

      {!strength ? (
        <Card>
          <span className={styles.sectionTitle}>{workoutTypeLabel(workout) === 'Cycling' ? 'Cycling' : 'Pace and distance'}</span>
          <div className={styles.statGrid}>
            <div className={styles.stat}>
              <span className={styles.statLabel}>Distance</span>
              <span className={`${styles.statValue} qv-numeral`}>{distanceKm != null ? `${distanceKm.toFixed(2)} km` : '—'}</span>
            </div>
            <div className={styles.stat}>
              <span className={styles.statLabel}>Average pace</span>
              <span className={`${styles.statValue} qv-numeral`}>{pace != null ? `${pace.toFixed(1)} min/km` : '—'}</span>
            </div>
            {workout.avgPowerWatts != null ? (
              <div className={styles.stat}>
                <span className={styles.statLabel}>Avg. power</span>
                <span className={`${styles.statValue} qv-numeral`}>{Math.round(workout.avgPowerWatts)} W</span>
              </div>
            ) : null}
            {workout.maxPowerWatts != null ? (
              <div className={styles.stat}>
                <span className={styles.statLabel}>Max power</span>
                <span className={`${styles.statValue} qv-numeral`}>{Math.round(workout.maxPowerWatts)} W</span>
              </div>
            ) : null}
            {workout.normalizedPowerWatts != null ? (
              <div className={styles.stat}>
                <span className={styles.statLabel}>Normalized power</span>
                <span className={`${styles.statValue} qv-numeral`}>{Math.round(workout.normalizedPowerWatts)} W</span>
              </div>
            ) : null}
            {workout.avgCadenceRpm != null ? (
              <div className={styles.stat}>
                <span className={styles.statLabel}>Avg. cadence</span>
                <span className={`${styles.statValue} qv-numeral`}>{Math.round(workout.avgCadenceRpm)} rpm</span>
              </div>
            ) : null}
            {workout.maxCadenceRpm != null ? (
              <div className={styles.stat}>
                <span className={styles.statLabel}>Max cadence</span>
                <span className={`${styles.statValue} qv-numeral`}>{Math.round(workout.maxCadenceRpm)} rpm</span>
              </div>
            ) : null}
          </div>
          {splits.length > 0 ? (
            <table className={styles.table}>
              <thead>
                <tr>
                  <th>Km</th>
                  <th>Pace</th>
                  <th>Duration</th>
                </tr>
              </thead>
              <tbody>
                {splits.map((split) => (
                  <tr key={split.kilometer}>
                    <td className="qv-numeral">{split.kilometer}</td>
                    <td className="qv-numeral">{split.paceMinPerKm != null ? `${split.paceMinPerKm.toFixed(1)} min/km` : '—'}</td>
                    <td className="qv-numeral">{split.durationSeconds != null ? `${Math.round(split.durationSeconds / 60)} min` : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          ) : (
            <span className={styles.note}>No kilometer splits were synced for this workout.</span>
          )}
        </Card>
      ) : null}

      {strength ? (
        <Card>
          <span className={styles.sectionTitle}>Strength training</span>
          <div className={styles.statGrid}>
            <div className={styles.stat}>
              <span className={styles.statLabel}>Exercises</span>
              <span className={`${styles.statValue} qv-numeral`}>{workout.progressaDetails?.exerciseCount ?? 0}</span>
            </div>
            <div className={styles.stat}>
              <span className={styles.statLabel}>Total sets</span>
              <span className={`${styles.statValue} qv-numeral`}>{workout.progressaDetails?.totalSets ?? 0}</span>
            </div>
            <div className={styles.stat}>
              <span className={styles.statLabel}>Training volume</span>
              <span className={`${styles.statValue} qv-numeral`}>
                {workout.progressaDetails?.hasVolumeData ? `${Math.round(workout.progressaDetails.totalVolumeKg)} kg` : '—'}
              </span>
            </div>
          </div>
          {muscleVolumes.length > 0 ? (
            <div>
              <span className={styles.exerciseMeta}>Volume per muscle group</span>
              {muscleVolumes.map((entry) => (
                <div key={entry.muscleGroup} className={styles.muscleGroupRow}>
                  <span>{entry.muscleGroup}</span>
                  <span className="qv-numeral">{Math.round(entry.volumeKg)} kg</span>
                </div>
              ))}
            </div>
          ) : null}
          {(workout.progressaDetails?.exercises ?? []).map((exercise) => (
            <ExerciseCard key={exercise.id} exercise={exercise} />
          ))}
          <span className={styles.note}>Estimated one-rep max uses the Epley formula and is an estimate, not a measured value.</span>
        </Card>
      ) : null}

      <UnavailableNote
        items={
          strength
            ? ['Exercise progression across workouts and personal records']
            : [
                'GPS route and elevation gain/loss',
                'Pace over time and heart rate over time (no intraday samples synced)',
                'Heart rate zones and heart rate recovery',
                'Minimum heart rate',
                'Recording device',
                'Personal records and performance trends across workouts',
              ]
        }
      />
    </AppLayout>
  )
}
