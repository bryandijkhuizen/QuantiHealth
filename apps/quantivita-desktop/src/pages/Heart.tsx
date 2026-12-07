import { useMemo, useState } from 'react'
import { AppLayout } from '../components/layout/AppLayout'
import { CardGrid } from '../components/widgets/Card'
import { DateRangeControl } from '../components/widgets/DateRangeControl'
import { LineChartCard } from '../components/widgets/LineChartCard'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { UnavailableNote } from '../components/widgets/UnavailableNote'
import { filterByDate, previousRange } from '../lib/dateRange'
import { comparePeriods, rollingAverage, seriesStats, sortedDaily, sortedWorkouts, toSeries, vo2MaxOf, workoutDate, useHealthData } from '../lib/health'
import type { DateRange, TrendPoint } from '../lib/types'
import styles from './Heart.module.css'

const DEFAULT_RANGE: DateRange = { id: '30d', from: null, to: null }

export function HeartPage() {
  const { health, error } = useHealthData()
  const [range, setRange] = useState<DateRange>(DEFAULT_RANGE)

  const daily = useMemo(() => sortedDaily(health?.daily), [health])
  const inRange = useMemo(() => filterByDate(daily, range, (day) => day.date), [daily, range])
  const latest = daily.at(-1) ?? null

  const workoutsInRange = useMemo(() => {
    const workouts = sortedWorkouts(health?.workouts)
    return filterByDate(workouts, range, workoutDate)
  }, [health, range])

  const restingSeries = useMemo(() => toSeries(inRange, 'restingHeartBpm'), [inRange])
  const restingAvg7 = useMemo(() => rollingAverage(restingSeries, 7), [restingSeries])
  const restingStats = useMemo(() => seriesStats(restingSeries), [restingSeries])

  const previousStats = useMemo(() => {
    const previous = previousRange(range)
    if (!previous) return null
    const previousDaily = filterByDate(daily, { id: 'custom', ...previous }, (day) => day.date)
    return seriesStats(toSeries(previousDaily, 'restingHeartBpm'))
  }, [daily, range])

  const restingTrend = comparePeriods(
    restingStats.average,
    previousStats?.average ?? null,
    (delta) => `${delta > 0 ? '+' : ''}${Math.round(delta)} bpm`,
  )

  const hrvSeries = useMemo(() => toSeries(inRange, 'hrvMs'), [inRange])
  const hrvAvg7 = useMemo(() => rollingAverage(hrvSeries, 7), [hrvSeries])

  const rangeSeries = useMemo(
    () => [toSeries(inRange, 'restingHeartBpm'), toSeries(inRange, 'maxHeartBpm')] as [TrendPoint[], TrendPoint[]],
    [inRange],
  )

  const vo2MaxSeries = useMemo(
    () => inRange.map((day) => ({ date: day.date, value: vo2MaxOf(day) })),
    [inRange],
  )
  const latestVo2Max = useMemo(() => {
    const value = vo2MaxOf(latest)
    return value != null ? Math.round(value * 10) / 10 : null
  }, [latest])

  const workoutHeartRates = workoutsInRange.map((workout) => workout.averageHeartRate).filter((value): value is number => value != null && value > 0)
  const workoutAverageHeartRate = workoutHeartRates.length
    ? Math.round(workoutHeartRates.reduce((sum, value) => sum + value, 0) / workoutHeartRates.length)
    : null

  if (error) {
    return (
      <AppLayout title="Heart">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Heart">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  return (
    <AppLayout title="Heart">
      <div className={styles.toolbar}>
        <DateRangeControl value={range} onChange={setRange} />
      </div>

      <CardGrid>
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Resting heart rate"
          value={latest?.restingHeartBpm != null ? Math.round(latest.restingHeartBpm) : '—'}
          unit="bpm"
          trend={restingTrend}
          sparklineValues={restingSeries.slice(-14).map((point) => point.value)}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Heart rate variability"
          value={latest?.hrvMs != null ? Math.round(latest.hrvMs * 10) / 10 : '—'}
          unit="ms"
          sparklineValues={hrvSeries.slice(-14).map((point) => point.value)}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Max heart rate"
          value={latest?.maxHeartBpm != null ? Math.round(latest.maxHeartBpm) : '—'}
          unit={latest?.maxHeartBpm != null ? 'bpm' : undefined}
          secondary={latest?.maxHeartBpm == null ? 'Not synced for this day' : 'Highest reading of the day'}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Cardio fitness"
          value={latestVo2Max ?? '—'}
          unit={latestVo2Max != null ? 'ml/kg/min' : undefined}
          secondary={latestVo2Max == null ? 'No VO2max field synced yet' : 'VO₂max'}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Respiratory rate"
          value={latest?.respiratoryRate != null ? Math.round(latest.respiratoryRate * 10) / 10 : '—'}
          unit={latest?.respiratoryRate != null ? 'br/min' : undefined}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Blood oxygen"
          value={latest?.oxygenSaturation != null ? Math.round(latest.oxygenSaturation) : '—'}
          unit={latest?.oxygenSaturation != null ? '%' : undefined}
        />
        <MetricWidget
          domain="heart"
          accentVar="--qv-domain-heart"
          label="Workout heart rate"
          value={workoutAverageHeartRate ?? '—'}
          unit={workoutAverageHeartRate != null ? 'bpm' : undefined}
          secondary={workoutAverageHeartRate != null ? 'Average across workouts in range' : 'No workouts with heart rate in range'}
        />
      </CardGrid>

      <LineChartCard
        title="Resting heart rate"
        subtitle="7-day rolling average"
        series={[
          { label: 'Resting heart rate', color: 'var(--qv-domain-heart)', points: restingSeries },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: restingAvg7 },
        ]}
      />

      <LineChartCard
        title="Heart rate variability"
        subtitle="7-day rolling average"
        series={[
          { label: 'HRV', color: 'var(--qv-domain-heart)', points: hrvSeries },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: hrvAvg7 },
        ]}
      />

      <LineChartCard
        title="Heart rate range per day"
        subtitle="Resting vs. daily maximum (no intraday samples synced)"
        series={[
          { label: 'Resting', color: 'var(--qv-domain-heart)', points: rangeSeries[0] },
          { label: 'Daily max', color: 'var(--qv-text-tertiary)', points: rangeSeries[1] },
        ]}
      />

      <LineChartCard title="Cardio fitness (VO₂max) progression" series={[{ label: 'VO₂max', color: 'var(--qv-domain-heart)', points: vo2MaxSeries }]} />

      <UnavailableNote
        items={[
          'Walking heart rate average and sleeping heart rate (only one resting value per day is synced)',
          'Heart rate throughout the day and heart rate zones (no intraday samples synced)',
          'Heart rate recovery',
          'ECG recordings',
          'High/low heart rate events and irregular rhythm notifications',
          'Minimum heart rate per workout',
        ]}
      />
    </AppLayout>
  )
}
