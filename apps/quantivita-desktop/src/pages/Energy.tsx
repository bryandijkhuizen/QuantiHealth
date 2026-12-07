import { useMemo, useState } from 'react'
import { AppLayout } from '../components/layout/AppLayout'
import { CardGrid } from '../components/widgets/Card'
import { DateRangeControl } from '../components/widgets/DateRangeControl'
import { LineChartCard } from '../components/widgets/LineChartCard'
import { MetricWidget } from '../components/widgets/MetricWidget'
import { UnavailableNote } from '../components/widgets/UnavailableNote'
import { filterByDate } from '../lib/dateRange'
import {
  cumulativeSeries,
  energyBalanceKcal,
  rollingAverage,
  seriesStats,
  sortedDaily,
  sortedWorkouts,
  toSeries,
  totalEnergyExpenditureKcal,
  useHealthData,
  workoutEnergyByDate,
} from '../lib/health'
import type { DateRange } from '../lib/types'
import styles from './Energy.module.css'

const DEFAULT_RANGE: DateRange = { id: '30d', from: null, to: null }

export function EnergyPage() {
  const { health, error } = useHealthData()
  const [range, setRange] = useState<DateRange>(DEFAULT_RANGE)

  const daily = useMemo(() => sortedDaily(health?.daily), [health])
  const inRange = useMemo(() => filterByDate(daily, range, (day) => day.date), [daily, range])
  const latest = daily.at(-1) ?? null

  const workoutEnergyByDay = useMemo(() => workoutEnergyByDate(sortedWorkouts(health?.workouts)), [health])

  const activeEnergy = useMemo(() => toSeries(inRange, 'activeEnergyKcal'), [inRange])
  const activeEnergyAvg7 = useMemo(() => rollingAverage(activeEnergy, 7), [activeEnergy])
  const activeEnergyStats = useMemo(() => seriesStats(activeEnergy), [activeEnergy])

  const workoutEnergy = useMemo(
    () => inRange.map((day) => ({ date: day.date, value: workoutEnergyByDay.get(day.date) ?? null })),
    [inRange, workoutEnergyByDay],
  )

  const nonWorkoutEnergy = useMemo(
    () =>
      inRange.map((day) => {
        const active = typeof day.activeEnergyKcal === 'number' ? day.activeEnergyKcal : null
        const workout = workoutEnergyByDay.get(day.date) ?? 0
        return { date: day.date, value: active != null ? Math.max(active - workout, 0) : null }
      }),
    [inRange, workoutEnergyByDay],
  )

  const dietaryEnergy = useMemo(() => toSeries(inRange, 'dietaryEnergyKcal'), [inRange])
  const dietaryStats = useMemo(() => seriesStats(dietaryEnergy), [dietaryEnergy])

  const restingEnergy = useMemo(() => toSeries(inRange, 'basalEnergyKcal'), [inRange])
  const restingStats = useMemo(() => seriesStats(restingEnergy), [restingEnergy])

  const totalEnergy = useMemo(
    () => inRange.map((day) => ({ date: day.date, value: totalEnergyExpenditureKcal(day) })),
    [inRange],
  )
  const totalStats = useMemo(() => seriesStats(totalEnergy), [totalEnergy])

  const energyBalance = useMemo(() => inRange.map((day) => ({ date: day.date, value: energyBalanceKcal(day) })), [inRange])
  const cumulativeBalance = useMemo(() => cumulativeSeries(energyBalance), [energyBalance])

  const latestWorkoutEnergy = latest ? workoutEnergyByDay.get(latest.date) ?? null : null
  const latestTotalEnergy = latest ? totalEnergyExpenditureKcal(latest) : null
  const latestBalance = latest ? energyBalanceKcal(latest) : null

  if (error) {
    return (
      <AppLayout title="Energy">
        <div className={styles.state}>{error}</div>
      </AppLayout>
    )
  }

  if (!health) {
    return (
      <AppLayout title="Energy">
        <div className={styles.state}>Loading…</div>
      </AppLayout>
    )
  }

  return (
    <AppLayout title="Energy">
      <div className={styles.toolbar}>
        <DateRangeControl value={range} onChange={setRange} />
      </div>

      <CardGrid>
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Active energy"
          value={latest?.activeEnergyKcal != null ? Math.round(latest.activeEnergyKcal) : '—'}
          unit="kcal"
          secondary={activeEnergyStats.average != null ? `${Math.round(activeEnergyStats.average)} kcal avg in range` : undefined}
        />
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Workout energy"
          value={latestWorkoutEnergy != null ? Math.round(latestWorkoutEnergy) : '—'}
          unit={latestWorkoutEnergy != null ? 'kcal' : undefined}
          secondary="Component of active energy, not additional"
        />
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Resting energy"
          value={latest?.basalEnergyKcal != null ? Math.round(latest.basalEnergyKcal) : '—'}
          unit={latest?.basalEnergyKcal != null ? 'kcal' : undefined}
          secondary={restingStats.average != null ? `${Math.round(restingStats.average)} kcal avg · Apple's estimate, not a lab measurement` : undefined}
        />
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Total energy expenditure"
          value={latestTotalEnergy != null ? Math.round(latestTotalEnergy) : '—'}
          unit={latestTotalEnergy != null ? 'kcal' : undefined}
          secondary={totalStats.average != null ? `${Math.round(totalStats.average)} kcal avg in range` : 'Active + resting energy'}
        />
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Dietary energy intake"
          value={latest?.dietaryEnergyKcal != null ? Math.round(latest.dietaryEnergyKcal) : '—'}
          unit={latest?.dietaryEnergyKcal != null ? 'kcal' : undefined}
          secondary={dietaryStats.average != null ? `${Math.round(dietaryStats.average)} kcal avg in range` : undefined}
        />
        <MetricWidget
          domain="energy"
          accentVar="--qv-domain-energy"
          label="Energy balance"
          value={latestBalance != null ? `${latestBalance > 0 ? '+' : ''}${Math.round(latestBalance)}` : '—'}
          unit={latestBalance != null ? 'kcal' : undefined}
          secondary="Dietary intake minus total expenditure"
        />
      </CardGrid>

      <LineChartCard
        title="Active energy"
        subtitle="7-day rolling average"
        series={[
          { label: 'Active energy', color: 'var(--qv-domain-energy)', points: activeEnergy },
          { label: '7-day average', color: 'var(--qv-text-tertiary)', points: activeEnergyAvg7 },
        ]}
      />

      <LineChartCard
        title="Active vs. resting energy"
        subtitle="Resting energy is Apple Health's estimate of basal metabolism, not a measured value"
        series={[
          { label: 'Active energy', color: 'var(--qv-domain-energy)', points: activeEnergy },
          { label: 'Resting energy', color: 'var(--qv-text-tertiary)', points: restingEnergy },
        ]}
      />

      <LineChartCard
        title="Workout vs. non-workout active energy"
        subtitle="Both are components of active energy, which is shown above"
        series={[
          { label: 'Workout energy', color: 'var(--qv-domain-energy)', points: workoutEnergy },
          { label: 'Non-workout active energy', color: 'var(--qv-text-tertiary)', points: nonWorkoutEnergy },
        ]}
      />

      <LineChartCard
        title="Dietary intake vs. total energy expenditure"
        subtitle="Total expenditure = active + resting energy"
        series={[
          { label: 'Dietary intake', color: 'var(--qv-domain-nutrition)', points: dietaryEnergy },
          { label: 'Total energy expenditure', color: 'var(--qv-domain-energy)', points: totalEnergy },
        ]}
      />

      <LineChartCard
        title="Energy balance"
        subtitle="Daily and cumulative — dietary intake minus total expenditure"
        series={[
          { label: 'Daily balance', color: 'var(--qv-domain-energy)', points: energyBalance },
          { label: 'Cumulative balance', color: 'var(--qv-text-tertiary)', points: cumulativeBalance },
        ]}
      />

      <UnavailableNote items={['Hourly energy expenditure (only daily totals are synced)']} />
    </AppLayout>
  )
}
