import { ComponentDemo, PageHeader, Section } from '../components/primitives'
import { ActivityRings, MetricWidget, MultiMetricSummary, ProgressIndicator, WorkoutSummaryCard } from '../components/widgets'
import {
  IconActivity,
  IconBody,
  IconEnergy,
  IconHeart,
  IconNutrition,
  IconRecovery,
  IconRun,
  IconSleep,
  IconWorkouts,
} from '../components/icons'
import { bodyWeight90d, domainTokens, hrv30d, restingHeartRate7d, sleepHours14d, vo2max12mo } from '../data/sampleData'
import { ShareCard, WorkoutCardGallery } from '../components/workoutCards'

export default function Widgets() {
  return (
    <div>
      <PageHeader title="Widgets" subtitle="Reusable, configurable cards — the atoms of every dashboard. Click a widget to see its hover state." />

      <Section title="Single metric">
        <ComponentDemo
          name="Single metric widget"
          usage="The simplest widget: one value, one unit, one icon. Used when trend data isn't meaningful (e.g. a static goal)."
          preview={<MetricWidget icon={<IconActivity />} label="Steps" value="8,241" color={domainTokens.activity} />}
          code={`<MetricWidget icon={<IconActivity />} label="Steps" value="8,241" color="${domainTokens.activity}" />`}
        />
      </Section>

      <Section title="Metric + sparkline">
        <ComponentDemo
          name="Sparkline widget"
          usage="Shows a value alongside its recent trajectory — 7 or 30 day sparkline — without a full chart's axis overhead."
          preview={<MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" color={domainTokens.heart} sparkline={restingHeartRate7d} />}
          code={`<MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" sparkline={last7Days} color="${domainTokens.heart}" />`}
        />
      </Section>

      <Section title="Metric + trend">
        <ComponentDemo
          name="Trend widget"
          usage="Pairs a value with a signed change versus the comparison period — up is not always 'good' (e.g. resting heart rate), so trend color follows the metric's own semantics, set per-widget."
          preview={
            <>
              <MetricWidget icon={<IconRecovery />} label="HRV" value={64} unit="ms" color={domainTokens.recovery} trend={{ direction: 'up', value: '+6% vs last week' }} />
              <MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" color={domainTokens.heart} trend={{ direction: 'down', value: '−2 bpm vs last week' }} />
            </>
          }
          code={`<MetricWidget … trend={{ direction: 'up', value: '+6% vs last week' }} />`}
        />
      </Section>

      <Section title="Domain cards" note="One instance of the metric widget per health domain, each using its own accent color.">
        <div className="sg-grid">
          <MetricWidget icon={<IconEnergy />} label="Active Energy" value={642} unit="kcal" color={domainTokens.energy} trend={{ direction: 'up', value: '+8%' }} />
          <MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" color={domainTokens.heart} sparkline={restingHeartRate7d} />
          <MetricWidget icon={<IconRecovery />} label="HRV (SDNN)" value={64} unit="ms" color={domainTokens.recovery} sparkline={hrv30d.slice(-7)} />
          <MetricWidget icon={<IconWorkouts />} label="VO₂max" value={44.6} unit="ml/kg/min" color={domainTokens.workouts} sparkline={vo2max12mo} />
          <MetricWidget icon={<IconSleep />} label="Sleep" value="7h 24m" color={domainTokens.sleep} sparkline={sleepHours14d} />
          <MetricWidget icon={<IconRecovery />} label="Recovery" value={82} unit="/100" color={domainTokens.recovery} trend={{ direction: 'up', value: '+5' }} />
          <MetricWidget icon={<IconBody />} label="Body Weight" value={78.2} unit="kg" color={domainTokens.body} sparkline={bodyWeight90d.slice(-7)} />
          <MetricWidget icon={<IconNutrition />} label="Calorie Intake" value={2180} unit="kcal" color={domainTokens.nutrition} />
        </div>
      </Section>

      <Section title="Activity rings">
        <ComponentDemo
          name="Activity rings"
          usage="The Move / Exercise / Stand summary, reused from Apple Health conventions. Ring color always matches the domain legend beside it, never relies on position alone."
          preview={<ActivityRings />}
          code={`<ActivityRings rings={[{label:'Move',value:0.92,color:energy},{label:'Exercise',value:0.74,color:activity},{label:'Stand',value:1,color:recovery}]} />`}
        />
      </Section>

      <Section title="Workout summary card">
        <ComponentDemo
          name="Workout summary"
          usage="The 'latest workout' widget on Overview, and the header of every workout detail page."
          preview={
            <WorkoutSummaryCard title="Morning Run" dateLabel="Nov 28, 2026 · 8:52 AM" distance="14.30 km" duration="1h 10m" pace="4:56 /km" icon={<IconRun width={18} height={18} />} color={domainTokens.workouts} />
          }
          code={`<WorkoutSummaryCard title="Morning Run" distance="14.30 km" duration="1h 10m" pace="4:56 /km" />`}
        />
      </Section>

      <Section title="Workout card showcase" note="One summary card per workout type, each using the matching domain accent.">
        <WorkoutCardGallery />
      </Section>

      <Section
        title="Shareable workout cards"
        note="Transparent, frosted-glass export cards for social sharing (Instagram, Strava, Substack) — light and dark, compact and expanded. Shown here over a sample background."
      >
        <div
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            gap: 20,
            padding: 24,
            borderRadius: 16,
            background: 'linear-gradient(135deg, #3a6b8a, #1f2d4a 60%, #0e1420)',
          }}
        >
          <ShareCard theme="dark" variant="expanded" />
          <ShareCard theme="dark" variant="compact" />
          <ShareCard theme="light" variant="expanded" />
          <ShareCard theme="light" variant="compact" />
        </div>
      </Section>

      <Section title="Progress indicators">
        <ComponentDemo
          name="Progress indicator"
          usage="Linear progress toward a goal — a weekly distance target, a macro goal."
          preview={
            <div style={{ display: 'flex', flexDirection: 'column', gap: 14, width: 240 }}>
              <ProgressIndicator value={0.68} label="Weekly distance goal" color={domainTokens.workouts} />
              <ProgressIndicator value={0.92} label="Protein goal" color={domainTokens.nutrition} />
            </div>
          }
          code={`<ProgressIndicator value={0.68} label="Weekly distance goal" color="${domainTokens.workouts}" />`}
        />
      </Section>

      <Section title="Multi-metric summary" note="Sizes: small, medium and large widget variants side by side.">
        <div className="sg-row" style={{ alignItems: 'flex-start' }}>
          <MetricWidget icon={<IconActivity />} label="Steps" value="8,241" color={domainTokens.activity} size="small" />
          <MetricWidget icon={<IconHeart />} label="Resting Heart Rate" value={54} unit="bpm" color={domainTokens.heart} sparkline={restingHeartRate7d} size="medium" />
          <MultiMetricSummary
            metrics={[
              { label: 'Energy', value: '2,418 kcal', color: domainTokens.energy },
              { label: 'Steps', value: '8,241', color: domainTokens.activity },
              { label: 'Sleep', value: '7h 24m', color: domainTokens.sleep },
            ]}
          />
        </div>
      </Section>
    </div>
  )
}
