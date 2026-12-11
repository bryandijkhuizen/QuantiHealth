import { PageHeader, Section } from '../components/primitives'
import { ActivityRings, MetricWidget, WorkoutSummaryCard } from '../components/widgets'
import { BarChart, DonutChart, HRZoneBar, LineChart, ScatterChart } from '../components/charts'
import { DataTable } from '../components/table'
import { DateRangeSelector, Dropdown, SearchField, SegmentedControl, Tabs, Toggle } from '../components/controls'
import {
  IconActivity,
  IconEnergy,
  IconHeart,
  IconRecovery,
  IconRun,
  IconSettings,
  IconSleep,
} from '../components/icons'
import {
  activeEnergy7d,
  domainTokens,
  hrZones,
  restingEnergy7d,
  restingHeartRate7d,
  vo2max12mo,
  workoutTypeDistribution,
  workoutsTable,
} from '../data/sampleData'

const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
const hrPoints = restingHeartRate7d.map((v, i) => ({ x: i, y: v }))

function Frame({ label, mobile, children }: { label: string; mobile?: boolean; children: React.ReactNode }) {
  return (
    <div className={`sg-frame${mobile ? ' mobile' : ''}`}>
      <div className="sg-frame-label">{label}</div>
      <div className="sg-frame-body">{children}</div>
    </div>
  )
}

export default function Layouts() {
  return (
    <div>
      <PageHeader title="Layouts" subtitle="Representative compositions showing the design system assembled into real screens." />

      <Section title="Desktop overview dashboard">
        <Frame label="Overview — desktop, 1280px+">
          <div className="sg-row" style={{ justifyContent: 'space-between', marginBottom: 16 }}>
            <div style={{ fontSize: 20, fontWeight: 700 }}>Overview</div>
            <DateRangeSelector />
          </div>
          <div className="sg-grid" style={{ marginBottom: 14 }}>
            <MetricWidget icon={<IconEnergy />} label="Total Energy" value={2418} unit="kcal" color={domainTokens.energy} />
            <MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" color={domainTokens.heart} sparkline={restingHeartRate7d} />
            <MetricWidget icon={<IconActivity />} label="Steps" value="8,241" color={domainTokens.activity} />
            <MetricWidget icon={<IconSleep />} label="Sleep" value="7h 24m" color={domainTokens.sleep} />
          </div>
          <div className="sg-grid cols-2">
            <div className="qv-card">
              <div style={{ fontWeight: 600, marginBottom: 10 }}>Heart rate — last 7 days</div>
              <LineChart points={hrPoints} color={domainTokens.heart} unit=" bpm" xTickLabels={days} />
            </div>
            <WorkoutSummaryCard title="Morning Run" dateLabel="Today · 6:45 AM" distance="8.2 km" duration="41:12" pace="5:01 /km" icon={<IconRun width={18} height={18} />} color={domainTokens.workouts} />
          </div>
        </Frame>
      </Section>

      <Section title="Mobile overview dashboard">
        <Frame label="Overview — mobile, 375px" mobile>
          <div style={{ fontSize: 18, fontWeight: 700, marginBottom: 12 }}>Overview</div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
            <MetricWidget icon={<IconEnergy />} label="Total Energy" value={2418} unit="kcal" color={domainTokens.energy} />
            <MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" color={domainTokens.heart} sparkline={restingHeartRate7d} />
            <div className="qv-card">
              <ActivityRings size={96} />
            </div>
          </div>
        </Frame>
      </Section>

      <Section title="Workout detail">
        <Frame label="Workout detail — Morning Run">
          <WorkoutSummaryCard title="Morning Run" dateLabel="Nov 28, 2026 · 8:52 AM · Apple Watch Ultra 2" distance="14.30 km" duration="1h 10m" pace="4:56 /km" icon={<IconRun width={18} height={18} />} color={domainTokens.workouts} />
          <div style={{ marginTop: 16 }}>
            <Tabs
              tabs={[
                {
                  label: 'Summary',
                  content: (
                    <div>
                      <div style={{ fontWeight: 600, marginBottom: 8 }}>Heart rate zones</div>
                      <HRZoneBar zones={hrZones} />
                    </div>
                  ),
                },
                { label: 'Splits', content: <div style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>Kilometer-by-kilometer pace table.</div> },
                { label: 'Route', content: <div style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>GPS route map.</div> },
              ]}
            />
          </div>
        </Frame>
      </Section>

      <Section title="Heart analytics">
        <Frame label="Heart">
          <div className="sg-row" style={{ justifyContent: 'space-between', marginBottom: 14 }}>
            <div style={{ fontSize: 18, fontWeight: 700 }}>Heart</div>
            <DateRangeSelector options={['7D', '30D', '90D']} defaultValue="30D" />
          </div>
          <div className="sg-grid" style={{ marginBottom: 14 }}>
            <MetricWidget icon={<IconHeart />} label="Resting" value={54} unit="bpm" color={domainTokens.heart} size="small" />
            <MetricWidget icon={<IconRecovery />} label="HRV" value={64} unit="ms" color={domainTokens.recovery} size="small" />
            <MetricWidget icon={<IconActivity />} label="VO₂max" value={44.6} unit="ml/kg/min" color={domainTokens.workouts} size="small" />
          </div>
          <div className="qv-card">
            <div style={{ fontWeight: 600, marginBottom: 10 }}>Resting heart rate trend</div>
            <LineChart points={hrPoints} color={domainTokens.heart} unit=" bpm" xTickLabels={days} />
          </div>
        </Frame>
      </Section>

      <Section title="Energy analytics">
        <Frame label="Energy">
          <div className="sg-row" style={{ justifyContent: 'space-between', marginBottom: 14 }}>
            <div style={{ fontSize: 18, fontWeight: 700 }}>Energy</div>
            <SegmentedControl options={['Day', 'Week', 'Month']} />
          </div>
          <div className="qv-card">
            <div style={{ fontWeight: 600, marginBottom: 10 }}>Active vs. resting energy</div>
            <BarChart
              data={activeEnergy7d.map((v, i) => ({ label: days[i], value: v + restingEnergy7d[i], stack: [v, restingEnergy7d[i]] }))}
              stackedColors={[domainTokens.energy, 'var(--qv-text-tertiary)']}
            />
          </div>
        </Frame>
      </Section>

      <Section title="Data Explorer">
        <Frame label="Data Explorer">
          <div className="sg-row" style={{ justifyContent: 'space-between', marginBottom: 14 }}>
            <SearchField placeholder="Search metrics…" />
            <div className="sg-row" style={{ gap: 8 }}>
              <Dropdown options={['VO₂max vs. pace', 'HRV vs. sleep', 'RHR vs. training load']} />
              <SegmentedControl options={['Scatter', 'Line', 'Table']} />
            </div>
          </div>
          <div className="qv-card">
            <ScatterChart points={vo2max12mo.map((v, i) => ({ x: v, y: 6.2 - i * 0.07 }))} color={domainTokens.recovery} />
          </div>
        </Frame>
      </Section>

      <Section title="Settings">
        <Frame label="Settings">
          <div className="sg-row" style={{ alignItems: 'center', gap: 8, marginBottom: 16 }}>
            <IconSettings width={18} height={18} />
            <div style={{ fontSize: 18, fontWeight: 700 }}>Settings</div>
          </div>
          <div className="qv-card" style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
            <div className="sg-row" style={{ justifyContent: 'space-between' }}>
              <span>Sync Apple Health automatically</span>
              <Toggle defaultOn />
            </div>
            <div className="sg-row" style={{ justifyContent: 'space-between' }}>
              <span>Show HRV overlay on Overview</span>
              <Toggle />
            </div>
            <div className="sg-row" style={{ justifyContent: 'space-between' }}>
              <span>Units</span>
              <Dropdown options={['Metric', 'Imperial']} />
            </div>
          </div>
        </Frame>
      </Section>

      <Section title="Reference tables & distributions">
        <div className="sg-grid cols-2">
          <DataTable
            columns={[
              { key: 'date', label: 'Date' },
              { key: 'type', label: 'Type' },
              { key: 'title', label: 'Title' },
              { key: 'duration', label: 'Duration' },
            ]}
            rows={workoutsTable.map(({ date, type, title, duration }) => ({ date, type, title, duration }))}
          />
          <div className="qv-card">
            <DonutChart segments={workoutTypeDistribution} />
          </div>
        </div>
      </Section>
    </div>
  )
}
