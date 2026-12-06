import { useMemo, useState } from 'react'
import { useNavigate } from 'react-router-dom'
import { AppLayout } from '../components/layout/AppLayout'
import { Card } from '../components/widgets/Card'
import { DateRangeControl } from '../components/widgets/DateRangeControl'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { filterByDate } from '../lib/dateRange'
import {
  formatDurationMinutes,
  formatWorkoutDateTime,
  sortedWorkouts,
  useHealthData,
  workoutDate,
  workoutDistanceKm,
  workoutEnergyKcal,
  workoutSourceLabel,
  workoutTitle,
  workoutTypeLabel,
} from '../lib/health'
import type { DateRange, Workout } from '../lib/types'
import styles from './Workouts.module.css'

const DEFAULT_RANGE: DateRange = { id: '90d', from: null, to: null }

type SortKey = 'date-desc' | 'date-asc' | 'duration-desc' | 'distance-desc' | 'energy-desc' | 'hr-desc'
type ViewMode = 'cards' | 'table'

const SORT_OPTIONS: Array<{ id: SortKey; label: string }> = [
  { id: 'date-desc', label: 'Newest first' },
  { id: 'date-asc', label: 'Oldest first' },
  { id: 'duration-desc', label: 'Longest duration' },
  { id: 'distance-desc', label: 'Longest distance' },
  { id: 'energy-desc', label: 'Highest energy' },
  { id: 'hr-desc', label: 'Highest avg. heart rate' },
]

function sortWorkouts(workouts: Workout[], sort: SortKey): Workout[] {
  const copy = [...workouts]
  switch (sort) {
    case 'date-asc':
      return copy.reverse()
    case 'duration-desc':
      return copy.sort((a, b) => (b.durationMinutes ?? 0) - (a.durationMinutes ?? 0))
    case 'distance-desc':
      return copy.sort((a, b) => (workoutDistanceKm(b) ?? 0) - (workoutDistanceKm(a) ?? 0))
    case 'energy-desc':
      return copy.sort((a, b) => (workoutEnergyKcal(b) ?? 0) - (workoutEnergyKcal(a) ?? 0))
    case 'hr-desc':
      return copy.sort((a, b) => (b.averageHeartRate ?? 0) - (a.averageHeartRate ?? 0))
    default:
      return copy
  }
}

export function WorkoutsPage() {
  const { health, error } = useHealthData()
  const navigate = useNavigate()
  const [range, setRange] = useState<DateRange>(DEFAULT_RANGE)
  const [source, setSource] = useState<string>('all')
  const [type, setType] = useState<string>('all')
  const [sort, setSort] = useState<SortKey>('date-desc')
  const [view, setView] = useState<ViewMode>('cards')

  const allWorkouts = useMemo(() => sortedWorkouts(health?.workouts), [health])

  const sources = useMemo(() => [...new Set(allWorkouts.map((workout) => workout.source || 'quantivita'))], [allWorkouts])
  const types = useMemo(() => [...new Set(allWorkouts.map((workout) => workoutTypeLabel(workout)))].sort(), [allWorkouts])

  const filtered = useMemo(() => {
    let result = filterByDate(allWorkouts, range, workoutDate)
    if (source !== 'all') result = result.filter((workout) => (workout.source || 'quantivita') === source)
    if (type !== 'all') result = result.filter((workout) => workoutTypeLabel(workout) === type)
    return sortWorkouts(result, sort)
  }, [allWorkouts, range, source, type, sort])

  const totalTrainingMinutes = filtered.reduce((sum, workout) => sum + (workout.durationMinutes ?? 0), 0)
  const totalDistanceKm = filtered.reduce((sum, workout) => sum + (workoutDistanceKm(workout) ?? 0), 0)
  const spanDays = useMemo(() => {
    if (filtered.length < 2) return 1
    const dates = filtered.map((workout) => workoutDate(workout)).filter((date): date is string => Boolean(date))
    if (dates.length < 2) return 1
    const span = Math.round((Date.parse(dates[0]) - Date.parse(dates.at(-1)!)) / 86_400_000) + 1
    return Math.max(span, 1)
  }, [filtered])
  const weeklyFrequency = filtered.length ? (filtered.length / spanDays) * 7 : 0

  function openWorkout(workout: Workout) {
    navigate(`/workouts/${encodeURIComponent(workout.id)}`)
  }

  if (error) {
    return (
      <AppLayout title="Workouts">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Workouts">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  return (
    <AppLayout title="Workouts">
      <div className={styles.toolbar}>
        <div className={styles.filters}>
          <DateRangeControl value={range} onChange={setRange} />
          <select className={styles.select} value={source} onChange={(event) => setSource(event.target.value)} aria-label="Source">
            <option value="all">All sources</option>
            {sources.map((item) => (
              <option key={item} value={item}>
                {item === 'progressa' ? 'Progressa' : item === 'quantivita' ? 'Apple Health' : item}
              </option>
            ))}
          </select>
          <select className={styles.select} value={type} onChange={(event) => setType(event.target.value)} aria-label="Workout type">
            <option value="all">All types</option>
            {types.map((item) => (
              <option key={item} value={item}>
                {item}
              </option>
            ))}
          </select>
          <select className={styles.select} value={sort} onChange={(event) => setSort(event.target.value as SortKey)} aria-label="Sort">
            {SORT_OPTIONS.map((option) => (
              <option key={option.id} value={option.id}>
                {option.label}
              </option>
            ))}
          </select>
        </div>
        <div className={styles.viewToggle}>
          <button
            type="button"
            className={view === 'cards' ? `${styles.viewToggleButton} ${styles.viewToggleButtonActive}` : styles.viewToggleButton}
            onClick={() => setView('cards')}
          >
            Cards
          </button>
          <button
            type="button"
            className={view === 'table' ? `${styles.viewToggleButton} ${styles.viewToggleButtonActive}` : styles.viewToggleButton}
            onClick={() => setView('table')}
          >
            Table
          </button>
        </div>
      </div>

      <div className={styles.summaryGrid}>
        <MetricWidget domain="workouts" accentVar="--qv-domain-workouts" label="Total workouts" value={filtered.length} />
        <MetricWidget domain="workouts" accentVar="--qv-domain-workouts" label="Training time" value={formatDurationMinutes(totalTrainingMinutes)} />
        <MetricWidget
          domain="workouts"
          accentVar="--qv-domain-workouts"
          label="Training frequency"
          value={weeklyFrequency ? weeklyFrequency.toFixed(1) : '—'}
          unit={weeklyFrequency ? '/ week' : undefined}
        />
        <MetricWidget
          domain="workouts"
          accentVar="--qv-domain-workouts"
          label="Total distance"
          value={totalDistanceKm ? totalDistanceKm.toFixed(1) : '—'}
          unit={totalDistanceKm ? 'km' : undefined}
        />
      </div>

      {filtered.length === 0 ? (
        <div className={styles.empty}>No workouts match these filters.</div>
      ) : view === 'cards' ? (
        <div className={styles.cardGrid}>
          {filtered.map((workout) => {
            const distanceKm = workoutDistanceKm(workout)
            const energy = workoutEnergyKcal(workout)
            return (
              <Card key={workout.id} onClick={() => openWorkout(workout)} className={styles.workoutCard}>
                <span className={styles.sourceBadge}>{workoutSourceLabel(workout)}</span>
                <div className={styles.workoutCardHeader}>
                  <span className={styles.workoutTitle}>{workoutTitle(workout)}</span>
                  <span className={styles.workoutDate}>{formatWorkoutDateTime(workout)}</span>
                </div>
                <div className={styles.workoutStats}>
                  <div className={styles.workoutStat}>
                    <span className={styles.workoutStatLabel}>Duration</span>
                    <span className={`${styles.workoutStatValue} qv-numeral`}>{formatDurationMinutes(workout.durationMinutes)}</span>
                  </div>
                  {distanceKm != null ? (
                    <div className={styles.workoutStat}>
                      <span className={styles.workoutStatLabel}>Distance</span>
                      <span className={`${styles.workoutStatValue} qv-numeral`}>{distanceKm.toFixed(2)} km</span>
                    </div>
                  ) : null}
                  {energy != null ? (
                    <div className={styles.workoutStat}>
                      <span className={styles.workoutStatLabel}>Energy</span>
                      <span className={`${styles.workoutStatValue} qv-numeral`}>{Math.round(energy)} kcal</span>
                    </div>
                  ) : null}
                  {workout.averageHeartRate != null ? (
                    <div className={styles.workoutStat}>
                      <span className={styles.workoutStatLabel}>Avg. HR</span>
                      <span className={`${styles.workoutStatValue} qv-numeral`}>{Math.round(workout.averageHeartRate)} bpm</span>
                    </div>
                  ) : null}
                </div>
              </Card>
            )
          })}
        </div>
      ) : (
        <Card>
          <table className={styles.table}>
            <thead>
              <tr>
                <th>Workout</th>
                <th>Date</th>
                <th>Duration</th>
                <th>Distance</th>
                <th>Energy</th>
                <th>Avg. HR</th>
                <th>Source</th>
              </tr>
            </thead>
            <tbody>
              {filtered.map((workout) => {
                const distanceKm = workoutDistanceKm(workout)
                const energy = workoutEnergyKcal(workout)
                return (
                  <tr key={workout.id} className={styles.tableRow} onClick={() => openWorkout(workout)}>
                    <td>{workoutTitle(workout)}</td>
                    <td>{formatWorkoutDateTime(workout)}</td>
                    <td className="qv-numeral">{formatDurationMinutes(workout.durationMinutes)}</td>
                    <td className="qv-numeral">{distanceKm != null ? `${distanceKm.toFixed(2)} km` : '—'}</td>
                    <td className="qv-numeral">{energy != null ? `${Math.round(energy)} kcal` : '—'}</td>
                    <td className="qv-numeral">{workout.averageHeartRate != null ? `${Math.round(workout.averageHeartRate)} bpm` : '—'}</td>
                    <td>{workoutSourceLabel(workout)}</td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </Card>
      )}
    </AppLayout>
  )
}
