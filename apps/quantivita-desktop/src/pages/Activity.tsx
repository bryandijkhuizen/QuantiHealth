import { useMemo, useState } from 'react'
import { AppLayout } from '../components/layout/AppLayout'
import { DateRangeControl } from '../components/widgets/DateRangeControl'
import { CardGrid } from '../components/widgets/Card'
import { LineChartCard } from '../components/widgets/LineChartCard'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { UnavailableNote } from '../components/widgets/UnavailableNote'
import { filterByDate } from '../lib/dateRange'
import { rollingAverage, seriesStats, sortedDaily, toSeries, useHealthData } from '../lib/health'
import type { DateRange } from '../lib/types'
import styles from './Activity.module.css'

const DEFAULT_RANGE: DateRange = { id: '30d', from: null, to: null }

export function ActivityPage() {
  const { health, error } = useHealthData()
  const [range, setRange] = useState<DateRange>(DEFAULT_RANGE)

  const daily = useMemo(() => sortedDaily(health?.daily), [health])
  const inRange = useMemo(() => filterByDate(daily, range, (day) => day.date), [daily, range])
  const latest = daily.at(-1) ?? null

  const steps = useMemo(() => toSeries(inRange, 'steps'), [inRange])
  const stepsAvg7 = useMemo(() => rollingAverage(steps, 7), [steps])
  const activeEnergy = useMemo(() => toSeries(inRange, 'activeEnergyKcal'), [inRange])
  const activeEnergyAvg7 = useMemo(() => rollingAverage(activeEnergy, 7), [activeEnergy])

  const stepsStats = useMemo(() => seriesStats(steps), [steps])
  const energyStats = useMemo(() => seriesStats(activeEnergy), [activeEnergy])

  if (error) {
    return (
      <AppLayout title="Activity">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Activity">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  return (
    <AppLayout title="Activity">
      <div className={styles.toolbar}>
        <DateRangeControl value={range} onChange={setRange} />
      </div>

      <CardGrid>
        <MetricWidget
          domain="activity"
          accentVar="--qv-domain-activity"
          label="Steps"
          value={latest?.steps != null ? Math.round(latest.steps).toLocaleString() : '—'}
          secondary={stepsStats.average != null ? `${Math.round(stepsStats.average).toLocaleString()} avg in range` : undefined}
        />
        <MetricWidget
          domain="activity"
          accentVar="--qv-domain-activity"
          label="Active energy"
          value={latest?.activeEnergyKcal != null ? Math.round(latest.activeEnergyKcal) : '—'}
          unit="kcal"
          secondary={energyStats.average != null ? `${Math.round(energyStats.average)} kcal avg in range` : undefined}
        />
      </CardGrid>

      <LineChartCard
        title="Daily step counts"
        subtitle="7-day rolling average"
        series={[
          { label: 'Steps', color: 'var(--qv-domain-activity)', points: steps },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: stepsAvg7 },
        ]}
      />

      <LineChartCard
        title="Active energy"
        subtitle="7-day rolling average"
        series={[
          { label: 'Active energy', color: 'var(--qv-domain-activity)', points: activeEnergy },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: activeEnergyAvg7 },
        ]}
      />

      <UnavailableNote
        items={[
          'Walking, running and cycling distance breakdown',
          'Flights climbed',
          'Exercise minutes and stand hours (Activity rings)',
          'Walking speed, step length, walking asymmetry and double support time',
          'Hourly activity distribution (only daily totals are synced, no intraday samples)',
        ]}
      />
    </AppLayout>
  )
}
