import { useMemo, useState } from 'react'
import { AppLayout } from '../components/layout/AppLayout'
import { CardGrid } from '../components/widgets/Card'
import { DateRangeControl } from '../components/widgets/DateRangeControl'
import { LineChartCard } from '../components/widgets/LineChartCard'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { UnavailableNote } from '../components/widgets/UnavailableNote'
import { filterByDate, previousRange } from '../lib/dateRange'
import {
  comparePeriods,
  formatDurationMinutes,
  rollingAverage,
  seriesStats,
  sortedDaily,
  sortedWorkouts,
  toSeries,
  trainingMinutesByDate,
  useHealthData,
} from '../lib/health'
import type { DateRange, TrendPoint } from '../lib/types'
import styles from './Recovery.module.css'

const DEFAULT_RANGE: DateRange = { id: '30d', from: null, to: null }

export function RecoveryPage() {
  const { health, error } = useHealthData()
  const [range, setRange] = useState<DateRange>(DEFAULT_RANGE)

  const daily = useMemo(() => sortedDaily(health?.daily), [health])
  const inRange = useMemo(() => filterByDate(daily, range, (day) => day.date), [daily, range])
  const latest = daily.at(-1) ?? null

  const recoverySeries = useMemo(() => toSeries(inRange, 'recoveryScore'), [inRange])
  const recoveryAvg7 = useMemo(() => rollingAverage(recoverySeries, 7), [recoverySeries])
  const recoveryStats = useMemo(() => seriesStats(recoverySeries), [recoverySeries])

  const previousRecoveryStats = useMemo(() => {
    const previous = previousRange(range)
    if (!previous) return null
    const previousDaily = filterByDate(daily, { id: 'custom', ...previous }, (day) => day.date)
    return seriesStats(toSeries(previousDaily, 'recoveryScore'))
  }, [daily, range])

  const recoveryTrend = comparePeriods(
    recoveryStats.average,
    previousRecoveryStats?.average ?? null,
    (delta) => `${delta > 0 ? '+' : ''}${Math.round(delta)} pts`,
  )

  const hrvSeries = useMemo(() => toSeries(inRange, 'hrvMs'), [inRange])
  const restingSeries = useMemo(() => toSeries(inRange, 'restingHeartBpm'), [inRange])

  // Training load: a simple duration-based proxy (minutes of workout time per day), not a
  // clinical training-load score. Computed over the full history so the 7/28-day rolling
  // averages have lookback before the start of the selected range, then clipped to it.
  const workouts = useMemo(() => sortedWorkouts(health?.workouts), [health])
  const trainingByDate = useMemo(() => trainingMinutesByDate(workouts), [workouts])
  const dailyTrainingFull = useMemo(
    () => daily.map((day): TrendPoint => ({ date: day.date, value: trainingByDate.get(day.date) ?? 0 })),
    [daily, trainingByDate],
  )
  const trainingAvg7Full = useMemo(() => rollingAverage(dailyTrainingFull, 7), [dailyTrainingFull])
  const trainingAvg28Full = useMemo(() => rollingAverage(dailyTrainingFull, 28), [dailyTrainingFull])
  const trainingInRange = useMemo(() => filterByDate(dailyTrainingFull, range, (point) => point.date), [dailyTrainingFull, range])
  const trainingAvg7InRange = useMemo(() => filterByDate(trainingAvg7Full, range, (point) => point.date), [trainingAvg7Full, range])
  const trainingAvg28InRange = useMemo(() => filterByDate(trainingAvg28Full, range, (point) => point.date), [trainingAvg28Full, range])

  const latestAcute = trainingAvg7Full.at(-1)?.value ?? null
  const latestChronic = trainingAvg28Full.at(-1)?.value ?? null
  const acwr = latestAcute != null && latestChronic != null && latestChronic > 0 ? latestAcute / latestChronic : null

  if (error) {
    return (
      <AppLayout title="Recovery">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Recovery">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  return (
    <AppLayout title="Recovery">
      <div className={styles.toolbar}>
        <DateRangeControl value={range} onChange={setRange} />
      </div>

      <CardGrid>
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Recovery score"
          value={latest?.recoveryScore != null ? Math.round(latest.recoveryScore) : '—'}
          unit={latest?.recoveryScore != null ? '/ 100' : undefined}
          trend={recoveryTrend}
          sparklineValues={recoverySeries.slice(-14).map((point) => point.value)}
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Sleep duration"
          value={latest?.sleepMinutes != null ? formatDurationMinutes(latest.sleepMinutes) : '—'}
          secondary="A key input to recovery"
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Heart rate variability"
          value={latest?.hrvMs != null ? Math.round(latest.hrvMs * 10) / 10 : '—'}
          unit={latest?.hrvMs != null ? 'ms' : undefined}
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Resting heart rate"
          value={latest?.restingHeartBpm != null ? Math.round(latest.restingHeartBpm) : '—'}
          unit={latest?.restingHeartBpm != null ? 'bpm' : undefined}
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Training load"
          value={latestAcute != null ? Math.round(latestAcute) : '—'}
          unit={latestAcute != null ? 'min/day' : undefined}
          secondary="7-day average workout minutes per day"
        />
        <MetricWidget
          domain="recovery"
          accentVar="--qv-domain-recovery"
          label="Training load ratio"
          value={acwr != null ? acwr.toFixed(2) : '—'}
          secondary="7-day vs. 28-day average training minutes — a simple load estimate, not a medical assessment"
        />
      </CardGrid>

      <LineChartCard
        title="Recovery score"
        subtitle="7-day rolling average"
        series={[
          { label: 'Recovery score', color: 'var(--qv-domain-recovery)', points: recoverySeries },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: recoveryAvg7 },
        ]}
      />

      <LineChartCard
        title="Recovery inputs: HRV vs. resting heart rate"
        subtitle="Each line scaled to its own range, to compare trends rather than absolute values"
        series={[
          { label: 'HRV', color: 'var(--qv-domain-recovery)', points: hrvSeries },
          { label: 'Resting heart rate', color: 'var(--qv-domain-heart)', points: restingSeries },
        ]}
      />

      <LineChartCard
        title="Training load"
        subtitle="Daily workout minutes, with 7-day average"
        series={[
          { label: 'Daily training minutes', color: 'var(--qv-domain-recovery)', points: trainingInRange },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: trainingAvg7InRange },
        ]}
      />

      <LineChartCard
        title="Acute vs. chronic training load"
        subtitle="7-day average vs. 28-day average workout minutes per day"
        series={[
          { label: 'Acute (7-day)', color: 'var(--qv-domain-recovery)', points: trainingAvg7InRange },
          { label: 'Chronic (28-day)', color: 'var(--qv-text-tertiary)', points: trainingAvg28InRange },
        ]}
      />

      <UnavailableNote
        items={[
          'Training readiness score (the iOS app computes a recovery score, but no separate readiness score)',
          'Sleep consistency and deviations from personal sleep-timing baselines (no bedtime/wake-up timestamps are synced)',
          'Recovery score contributors breakdown (only the combined score is synced, not its components)',
        ]}
      />
    </AppLayout>
  )
}
