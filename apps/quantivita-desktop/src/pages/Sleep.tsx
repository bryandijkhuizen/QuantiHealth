import { useMemo, useState } from 'react'
import { AppLayout } from '../components/layout/AppLayout'
import { CardGrid } from '../components/widgets/Card'
import { DateRangeControl } from '../components/widgets/DateRangeControl'
import { LineChartCard } from '../components/widgets/LineChartCard'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { UnavailableNote } from '../components/widgets/UnavailableNote'
import { filterByDate, previousRange } from '../lib/dateRange'
import { comparePeriods, formatDurationMinutes, rollingAverage, seriesStats, sortedDaily, toSeries, useHealthData } from '../lib/health'
import type { DateRange } from '../lib/types'
import styles from './Sleep.module.css'

const DEFAULT_RANGE: DateRange = { id: '30d', from: null, to: null }

export function SleepPage() {
  const { health, error } = useHealthData()
  const [range, setRange] = useState<DateRange>(DEFAULT_RANGE)

  const daily = useMemo(() => sortedDaily(health?.daily), [health])
  const inRange = useMemo(() => filterByDate(daily, range, (day) => day.date), [daily, range])
  const latest = daily.at(-1) ?? null

  const sleepSeries = useMemo(() => toSeries(inRange, 'sleepMinutes'), [inRange])
  const sleepAvg7 = useMemo(() => rollingAverage(sleepSeries, 7), [sleepSeries])
  const sleepStats = useMemo(() => seriesStats(sleepSeries), [sleepSeries])

  const scoreSeries = useMemo(() => toSeries(inRange, 'sleepScore'), [inRange])
  const recoverySeries = useMemo(() => toSeries(inRange, 'recoveryScore'), [inRange])
  const restingSeries = useMemo(() => toSeries(inRange, 'restingHeartBpm'), [inRange])

  const previousSleepStats = useMemo(() => {
    const previous = previousRange(range)
    if (!previous) return null
    const previousDaily = filterByDate(daily, { id: 'custom', ...previous }, (day) => day.date)
    return seriesStats(toSeries(previousDaily, 'sleepMinutes'))
  }, [daily, range])

  const sleepTrend = comparePeriods(sleepStats.average, previousSleepStats?.average ?? null, (delta) => formatDeltaMinutes(delta))

  if (error) {
    return (
      <AppLayout title="Sleep">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Sleep">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  return (
    <AppLayout title="Sleep">
      <div className={styles.toolbar}>
        <DateRangeControl value={range} onChange={setRange} />
      </div>

      <CardGrid>
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Sleep duration"
          value={latest?.sleepMinutes != null ? formatDurationMinutes(latest.sleepMinutes) : '—'}
          trend={sleepTrend}
          sparklineValues={sleepSeries.slice(-14).map((point) => point.value)}
          secondary={sleepStats.average != null ? `${formatDurationMinutes(sleepStats.average)} avg in range` : undefined}
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Sleep score"
          value={latest?.sleepScore != null ? Math.round(latest.sleepScore) : '—'}
          unit={latest?.sleepScore != null ? '/ 100' : undefined}
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Resting heart rate"
          value={latest?.restingHeartBpm != null ? Math.round(latest.restingHeartBpm) : '—'}
          unit={latest?.restingHeartBpm != null ? 'bpm' : undefined}
          secondary="Day's resting reading, not isolated to sleep"
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Heart rate variability"
          value={latest?.hrvMs != null ? Math.round(latest.hrvMs * 10) / 10 : '—'}
          unit={latest?.hrvMs != null ? 'ms' : undefined}
          secondary="Day's latest reading, not isolated to sleep"
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Respiratory rate"
          value={latest?.respiratoryRate != null ? Math.round(latest.respiratoryRate * 10) / 10 : '—'}
          unit={latest?.respiratoryRate != null ? 'br/min' : undefined}
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Blood oxygen"
          value={latest?.oxygenSaturation != null ? Math.round(latest.oxygenSaturation) : '—'}
          unit={latest?.oxygenSaturation != null ? '%' : undefined}
        />
        <MetricWidget
          domain="sleep"
          accentVar="--qv-domain-sleep"
          label="Wrist temperature"
          value={latest?.wristTemperatureC != null ? latest.wristTemperatureC.toFixed(1) : '—'}
          unit={latest?.wristTemperatureC != null ? '°C' : undefined}
        />
      </CardGrid>

      <LineChartCard
        title="Sleep duration"
        subtitle="7-day rolling average"
        series={[
          { label: 'Sleep duration', color: 'var(--qv-domain-sleep)', points: sleepSeries },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: sleepAvg7 },
        ]}
      />

      <LineChartCard title="Sleep score" series={[{ label: 'Sleep score', color: 'var(--qv-domain-sleep)', points: scoreSeries }]} />

      <LineChartCard
        title="Sleep duration vs. recovery score"
        subtitle="Each line scaled to its own range, to compare trends rather than absolute values"
        series={[
          { label: 'Sleep duration', color: 'var(--qv-domain-sleep)', points: sleepSeries },
          { label: 'Recovery score', color: 'var(--qv-domain-recovery)', points: recoverySeries },
        ]}
      />

      <LineChartCard
        title="Sleep duration vs. resting heart rate"
        subtitle="Each line scaled to its own range, to compare trends rather than absolute values"
        series={[
          { label: 'Sleep duration', color: 'var(--qv-domain-sleep)', points: sleepSeries },
          { label: 'Resting heart rate', color: 'var(--qv-domain-heart)', points: restingSeries },
        ]}
      />

      <UnavailableNote
        items={[
          'Sleep stage breakdown (REM, core, deep, awake) — the iOS app already computes this on-device for its own recovery score, but doesn’t yet upload it to the homeserver',
          'Bedtime, wake-up time and sleep interruptions (no timestamps are synced, only nightly totals)',
          'Sleep efficiency and sleep consistency, both of which depend on the above',
          'Sleep stage timeline and sleep calendar visualizations, which depend on stage and timestamp data',
          'Sleeping-specific heart rate and overnight-only HRV — the values shown are the day’s readings, not isolated to the sleep period',
        ]}
      />
    </AppLayout>
  )
}

function formatDeltaMinutes(delta: number): string {
  const sign = delta > 0 ? '+' : '-'
  return `${sign}${formatDurationMinutes(Math.abs(delta))}`
}
