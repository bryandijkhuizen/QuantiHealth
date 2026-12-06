import { PageHeader, Section } from '../components/primitives'
import { domainTokens } from '../data/sampleData'
import {
  IconActivity,
  IconBody,
  IconEnergy,
  IconHeart,
  IconNutrition,
  IconRecovery,
  IconSleep,
  IconWorkouts,
} from '../components/icons'

const pillars = [
  { title: 'Connect', body: 'Collect and integrate personal health data from multiple sources.' },
  { title: 'Explore', body: 'Browse, filter and visualize health data.' },
  { title: 'Understand', body: 'Discover trends, patterns and relationships between metrics.' },
  { title: 'Share', body: 'Export widgets, workout summaries and visualizations.' },
]

const domains = [
  { label: 'Activity', icon: IconActivity, color: domainTokens.activity },
  { label: 'Workouts', icon: IconWorkouts, color: domainTokens.workouts },
  { label: 'Heart', icon: IconHeart, color: domainTokens.heart },
  { label: 'Energy', icon: IconEnergy, color: domainTokens.energy },
  { label: 'Sleep', icon: IconSleep, color: domainTokens.sleep },
  { label: 'Recovery', icon: IconRecovery, color: domainTokens.recovery },
  { label: 'Body', icon: IconBody, color: domainTokens.body },
  { label: 'Nutrition', icon: IconNutrition, color: domainTokens.nutrition },
]

export default function Introduction() {
  return (
    <div>
      <PageHeader
        title="Quantivita Style Guide"
        subtitle="The single source of truth for Quantivita's visual identity, design tokens, components and interaction patterns — shared across iOS, web and desktop."
      />

      <Section title="Design philosophy" note="Minimal interface, maximal data depth.">
        <div className="qv-card">
          <p style={{ color: 'var(--qv-text-secondary)', lineHeight: 'var(--qv-line-height-relaxed)' }}>
            Quantivita should feel like a modern, native Apple-inspired application combined with a professional
            analytics dashboard: minimalistic, generous whitespace, neutral surfaces, subtle borders, rounded cards,
            minimal shadows, clear typographic hierarchy, restrained color and smooth, native-feeling interactions —
            in both light and dark mode.
          </p>
        </div>
      </Section>

      <Section title="Core pillars">
        <div className="sg-grid">
          {pillars.map((p) => (
            <div className="qv-card" key={p.title}>
              <div style={{ fontWeight: 600, marginBottom: 4 }}>{p.title}</div>
              <div style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>{p.body}</div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="Health domains" note="Each domain has one consistent accent color, used sparingly — for metric values, chart series, icons and subtle highlights. Surrounding chrome stays neutral.">
        <div className="sg-grid">
          {domains.map((d) => (
            <div className="qv-card" key={d.label} style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
              <d.icon width={20} height={20} style={{ color: d.color }} />
              <span style={{ fontWeight: 500 }}>{d.label}</span>
            </div>
          ))}
        </div>
      </Section>

      <Section title="How to use this guide">
        <div className="qv-card">
          <ul style={{ margin: 0, paddingLeft: 18, color: 'var(--qv-text-secondary)', fontSize: 14, lineHeight: 1.8 }}>
            <li>Every color, spacing value and token is click-to-copy.</li>
            <li>Components are live and interactive, not screenshots — hover, focus and click them.</li>
            <li>
              The <strong>Design Tokens</strong> page is the canonical, downloadable source (JSON, CSS, SwiftUI) —
              every other page reads from the same values.
            </li>
            <li>Toggle light/dark mode from the sidebar at any time; every example on every page responds.</li>
          </ul>
        </div>
      </Section>
    </div>
  )
}
