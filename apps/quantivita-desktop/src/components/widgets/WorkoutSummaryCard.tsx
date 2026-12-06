import type { OverviewWorkout } from '../../lib/types'
import { Card } from './Card'
import styles from './WorkoutSummaryCard.module.css'

function formatDuration(minutes: number) {
  const hours = Math.floor(minutes / 60)
  const remaining = Math.round(minutes % 60)
  return hours > 0 ? `${hours}h ${remaining}m` : `${remaining}m`
}

function formatPace(paceMinPerKm: number | null) {
  if (paceMinPerKm == null) return '—'
  const minutes = Math.floor(paceMinPerKm)
  const seconds = Math.round((paceMinPerKm - minutes) * 60)
  return `${minutes}:${String(seconds).padStart(2, '0')}/km`
}

export function WorkoutSummaryCard({ workout }: { workout: OverviewWorkout | null }) {
  if (!workout) {
    return (
      <Card>
        <span className={styles.label}>Latest workout</span>
        <span className={styles.empty}>No workouts synced yet.</span>
      </Card>
    )
  }

  return (
    <Card>
      <span className={styles.label}>Latest workout</span>
      <span className={styles.title}>{workout.title}</span>
      <div className={styles.stats}>
        {workout.distanceKm != null ? (
          <div className={styles.stat}>
            <span className={styles.statLabel}>Distance</span>
            <span className={`${styles.statValue} qv-numeral`}>{workout.distanceKm.toFixed(2)} km</span>
          </div>
        ) : null}
        <div className={styles.stat}>
          <span className={styles.statLabel}>Duration</span>
          <span className={`${styles.statValue} qv-numeral`}>{formatDuration(workout.durationMinutes)}</span>
        </div>
        {workout.paceMinPerKm != null ? (
          <div className={styles.stat}>
            <span className={styles.statLabel}>Pace</span>
            <span className={`${styles.statValue} qv-numeral`}>{formatPace(workout.paceMinPerKm)}</span>
          </div>
        ) : workout.energyKcal != null ? (
          <div className={styles.stat}>
            <span className={styles.statLabel}>Energy</span>
            <span className={`${styles.statValue} qv-numeral`}>{Math.round(workout.energyKcal)} kcal</span>
          </div>
        ) : null}
      </div>
    </Card>
  )
}
