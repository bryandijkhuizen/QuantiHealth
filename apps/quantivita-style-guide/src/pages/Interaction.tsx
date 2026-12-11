import { useState } from 'react'
import { PageHeader, Section } from '../components/primitives'
import { DateRangeSelector } from '../components/controls'
import { LineChart } from '../components/charts'
import { domainTokens, restingHeartRate7d } from '../data/sampleData'

const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']

export default function Interaction() {
  const [inspecting, setInspecting] = useState(false)
  const hrPoints = restingHeartRate7d.map((v, i) => ({ x: i, y: v }))

  return (
    <div>
      <PageHeader title="Interaction Patterns" subtitle="Consistent interaction rules applied across every domain, not re-decided per page." />

      <Section
        title="Date selection"
        note="The same date-range control appears identically on every domain page and widget configuration panel: Today, Yesterday, Last 7/30/90 days, This month, This year, All time, Custom."
      >
        <div className="qv-card">
          <DateRangeSelector options={['Today', '7D', '30D', '90D', '1Y', 'All']} />
        </div>
      </Section>

      <Section
        title="Chart interactions"
        note="Hover for a tooltip, click a widget to drill into its detailed analysis page. Every chart in this guide already supports hover — try the chart below."
      >
        <div className="qv-card">
          <LineChart points={hrPoints} color={domainTokens.heart} unit=" bpm" xTickLabels={days} />
        </div>
      </Section>

      <Section
        title="Data transparency"
        note="Users can always inspect the original measurement behind a derived value: timestamp, unit, device, source app, and whether a value is measured or derived."
      >
        <div className="qv-card">
          <button className="qv-btn qv-btn-secondary" onClick={() => setInspecting((v) => !v)}>
            {inspecting ? 'Hide' : 'Inspect'} measurement
          </button>
          {inspecting && (
            <div style={{ marginTop: 14, fontSize: 13, color: 'var(--qv-text-secondary)', display: 'grid', gridTemplateColumns: '140px 1fr', rowGap: 6 }}>
              <span>Value</span>
              <span className="qv-numeral">54 bpm</span>
              <span>Timestamp</span>
              <span>Dec 6, 2026 · 6:12 AM</span>
              <span>Source</span>
              <span>Apple Watch Ultra 2</span>
              <span>Type</span>
              <span>Measured (not derived)</span>
              <span>Sync status</span>
              <span>Synced 2 minutes ago</span>
            </div>
          )}
        </div>
      </Section>

      <Section title="Navigation drill-down" note="Every statistic or widget is clickable and leads to a more detailed view of the same metric — demonstrated by the hover affordance on widgets throughout this guide.">
        <div className="qv-card" style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>
          Overview widget → domain analytics page → metric detail page → individual measurement.
        </div>
      </Section>
    </div>
  )
}
