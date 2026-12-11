import { ComponentDemo, PageHeader, Section } from '../components/primitives'
import {
  BarChart,
  CalendarHeatmap,
  ChartEmptyState,
  DonutChart,
  Histogram,
  HRZoneBar,
  LineChart,
  MiniSparkline,
  ScatterChart,
  SleepTimeline,
} from '../components/charts'
import {
  activeEnergy7d,
  activityCalendar,
  domainTokens,
  elevationProfile,
  hrZones,
  macroSplit,
  restingEnergy7d,
  restingHeartRate7d,
  sleepStages,
  vo2max12mo,
  workoutTypeDistribution,
} from '../data/sampleData'

const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']

export default function Charts() {
  const hrPoints = restingHeartRate7d.map((v, i) => ({ x: i, y: v }))
  const hrWithGap = hrPoints.map((p, i) => (i === 3 ? { ...p, y: null } : p))
  const vo2Points = vo2max12mo.map((v, i) => ({ x: i, y: v }))
  const bandPoints = restingHeartRate7d.map((v, i) => ({ x: i, low: v - 6, high: v + 10 }))
  const paceByEffort = vo2max12mo.map((v, i) => ({ x: v, y: 6.2 - i * 0.07, label: `${v} VO₂max` }))
  const durationBuckets = [
    { label: '0-20m', count: 4 },
    { label: '20-40m', count: 9 },
    { label: '40-60m', count: 7 },
    { label: '60-80m', count: 3 },
    { label: '80m+', count: 1 },
  ]

  return (
    <div>
      <PageHeader
        title="Charts & Data Visualization"
        subtitle="Every chart shares padding, gridlines, axis labels, tooltips and legends. Missing data always breaks the line — it is never drawn as zero."
      />

      <Section title="Line & area">
        <ComponentDemo
          name="Line chart"
          usage="A single continuous metric over time — resting heart rate, VO₂max progression."
          preview={<LineChart points={hrPoints} color={domainTokens.heart} unit=" bpm" xTickLabels={days} />}
          code={`<LineChart points={last7Days} color="${domainTokens.heart}" unit=" bpm" />`}
        />
        <ComponentDemo
          name="Area chart"
          usage="Emphasizes magnitude under the curve — cumulative or volume-style metrics."
          preview={<LineChart points={vo2Points} color={domainTokens.workouts} variant="area" />}
          code={`<LineChart points={vo2max12mo} color="${domainTokens.workouts}" variant="area" />`}
        />
        <ComponentDemo
          name="Sparkline"
          usage="A tiny, axis-less trend used inside widgets — see the Widgets gallery."
          preview={<MiniSparkline values={restingHeartRate7d} color={domainTokens.heart} width={140} height={44} />}
          code={`<MiniSparkline values={last7Days} color="${domainTokens.heart}" />`}
        />
        <ComponentDemo
          name="Missing-data gap"
          usage="A sensor dropout or unsynced day must show as a visible gap, never a dip to zero — shown here for Wednesday."
          preview={<LineChart points={hrWithGap} color={domainTokens.heart} unit=" bpm" xTickLabels={days} />}
          code={`points.map(p => missing(p) ? { ...p, y: null } : p)  // null breaks the line, never 0`}
        />
      </Section>

      <Section title="Bar & histogram">
        <ComponentDemo
          name="Bar chart"
          usage="Discrete daily/weekly totals — active energy per day."
          preview={<BarChart data={activeEnergy7d.map((v, i) => ({ label: days[i], value: v }))} color={domainTokens.energy} />}
          code={`<BarChart data={activeEnergy7d} color="${domainTokens.energy}" />`}
        />
        <ComponentDemo
          name="Stacked bar chart"
          usage="Composition of a total — active vs. resting energy making up total expenditure."
          preview={
            <BarChart
              data={activeEnergy7d.map((v, i) => ({ label: days[i], value: v + restingEnergy7d[i], stack: [v, restingEnergy7d[i]] }))}
              stackedColors={[domainTokens.energy, 'var(--qv-text-tertiary)']}
            />
          }
          code={`<BarChart data={days} stackedColors={[energyColor, 'var(--qv-text-tertiary)']} />`}
        />
        <ComponentDemo
          name="Histogram"
          usage="Distribution of a metric across buckets — workout duration distribution over the last 90 days."
          preview={<Histogram buckets={durationBuckets} color={domainTokens.workouts} />}
          code={`<Histogram buckets={[{label:'0-20m',count:4}, …]} color="${domainTokens.workouts}" />`}
        />
      </Section>

      <Section title="Distribution & relationship">
        <ComponentDemo
          name="Donut chart"
          usage="Share of a whole with few categories — macronutrient split, workout type distribution."
          preview={<DonutChart segments={macroSplit} />}
          code={`<DonutChart segments={[{label:'Protein',value:138,color:heart}, …]} />`}
        />
        <ComponentDemo
          name="Scatter plot"
          usage="Correlating two metrics — VO₂max against pace, used in Data Explorer."
          preview={<ScatterChart points={paceByEffort} color={domainTokens.recovery} />}
          code={`<ScatterChart points={[{x: vo2max, y: pace}, …]} color="${domainTokens.recovery}" />`}
        />
        <ComponentDemo
          name="Calendar heatmap"
          usage="Daily intensity over a long window — activity consistency across a quarter."
          preview={<CalendarHeatmap cells={activityCalendar} color={domainTokens.activity} />}
          code={`<CalendarHeatmap cells={last84Days} color="${domainTokens.activity}" />`}
        />
      </Section>

      <Section title="Domain-specific charts">
        <ComponentDemo
          name="Heart rate zone chart"
          usage="Time spent in each HR zone during a workout."
          preview={<HRZoneBar zones={hrZones} />}
          code={`<HRZoneBar zones={[{zone:'Z2 Endurance', minutes:32, color:recovery}, …]} />`}
        />
        <ComponentDemo
          name="Sleep stage timeline"
          usage="A single night's sleep stages across the full time in bed."
          preview={<SleepTimeline stages={sleepStages} totalMinutes={442} />}
          code={`<SleepTimeline stages={nightStages} totalMinutes={442} />`}
        />
      </Section>

      <Section title="Advanced">
        <ComponentDemo
          name="Range chart"
          usage="A min/max band around a trend — daily heart-rate range around the resting average."
          preview={<LineChart points={hrPoints} color={domainTokens.heart} band={bandPoints.map((b) => ({ low: b.low, high: b.high }))} unit=" bpm" xTickLabels={days} />}
          code={`<LineChart points={avgHr} band={[{low, high}, …]} color="${domainTokens.heart}" />`}
        />
        <ComponentDemo
          name="Multi-axis chart"
          usage="Two metrics with different units and scales on the same timeline — pace against heart rate."
          preview={
            <LineChart
              points={hrPoints}
              color={domainTokens.heart}
              unit=" bpm"
              xTickLabels={days}
              secondary={{ points: activeEnergy7d.map((v, i) => ({ x: i, y: v })), color: domainTokens.energy }}
            />
          }
          code={`<LineChart points={heartRate} secondary={{ points: energy, color: energyColor }} />`}
        />
        <ComponentDemo
          name="Elevation profile"
          usage="Route elevation across a run or ride, usually paired with pace or power below it."
          preview={<LineChart points={elevationProfile.map((v, i) => ({ x: i, y: v }))} color={domainTokens.body} variant="elevation" unit="m" />}
          code={`<LineChart points={elevationSamples} color="${domainTokens.body}" variant="elevation" unit="m" />`}
        />
        <ComponentDemo
          name="Chart empty state"
          usage="A chart with no data at all for the selected range — distinct from a mid-series gap."
          preview={<ChartEmptyState />}
          code={`<ChartEmptyState label="No data for this range" />`}
        />
      </Section>

      <Section title="Reference: workout type distribution">
        <DonutChart segments={workoutTypeDistribution} />
      </Section>
    </div>
  )
}
