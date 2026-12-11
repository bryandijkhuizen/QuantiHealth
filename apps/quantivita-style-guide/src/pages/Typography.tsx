import { CodeBlock, PageHeader, Section } from '../components/primitives'

const scale = [
  { name: 'Metric Large', token: '--qv-font-size-metric-large', size: 48, weight: 700, sample: '2,418', context: 'kcal · hero metric on Overview' },
  { name: 'Metric Medium', token: '--qv-font-size-metric-medium', size: 32, weight: 700, sample: '54', context: 'bpm · widget primary value' },
  { name: 'Metric Small', token: '--qv-font-size-metric-small', size: 24, weight: 600, sample: '7h 24m', context: 'small widget value' },
  { name: 'Title 1', token: '--qv-font-size-title1', size: 28, weight: 700, sample: 'Overview', context: 'page title' },
  { name: 'Title 2', token: '--qv-font-size-title2', size: 22, weight: 600, sample: 'Heart rate — last 24 hours', context: 'section title' },
  { name: 'Title 3', token: '--qv-font-size-title3', size: 18, weight: 600, sample: 'Morning Run', context: 'card title' },
  { name: 'Body', token: '--qv-font-size-body', size: 15, weight: 400, sample: 'Resting heart rate trend compared with last week.', context: 'body copy' },
  { name: 'Caption', token: '--qv-font-size-caption', size: 13, weight: 500, sample: 'Resting Heart Rate', context: 'widget label' },
  { name: 'Footnote', token: '--qv-font-size-footnote', size: 11, weight: 500, sample: 'Source: Apple Watch Ultra 2', context: 'metadata' },
]

const weights = [
  { name: 'Regular', token: '--qv-font-weight-regular', value: 400 },
  { name: 'Medium', token: '--qv-font-weight-medium', value: 500 },
  { name: 'Semibold', token: '--qv-font-weight-semibold', value: 600 },
  { name: 'Bold', token: '--qv-font-weight-bold', value: 700 },
]

const lineHeights = [
  { name: 'Tight', token: '--qv-line-height-tight', value: 1.1 },
  { name: 'Snug', token: '--qv-line-height-snug', value: 1.25 },
  { name: 'Normal', token: '--qv-line-height-normal', value: 1.5 },
  { name: 'Relaxed', token: '--qv-line-height-relaxed', value: 1.6 },
]

export default function Typography() {
  return (
    <div>
      <PageHeader
        title="Typography"
        subtitle="An Apple-inspired system font stack with a strong numerical hierarchy. Metric values use tabular numerals so layouts never shift as digits change."
      />

      <Section title="Font family">
        <CodeBlock label="Font family" code={`font-family: -apple-system, BlinkMacSystemFont, 'SF Pro Text', 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;`} />
      </Section>

      <Section title="Type scale" note="Each row shows the token, a realistic sample and where it's used.">
        <div className="qv-card">
          {scale.map((s) => (
            <div className="sg-type-sample" key={s.name}>
              <div className="sg-type-meta">
                {s.name}
                <br />
                {s.token}
              </div>
              <div className="qv-numeral" style={{ fontSize: s.size, fontWeight: s.weight, letterSpacing: 'var(--qv-letter-spacing-tight)' }}>
                {s.sample}
              </div>
              <div style={{ marginLeft: 'auto', fontSize: 11, color: 'var(--qv-text-tertiary)' }}>{s.context}</div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="Tabular numerals" note="font-variant-numeric: tabular-nums keeps digit widths constant — critical for live-updating metric values and sparklines.">
        <div className="sg-row">
          {['54', '108', '2,418', '7h 24m'].map((v) => (
            <div key={v} className="qv-card qv-numeral" style={{ fontSize: 28, fontWeight: 700, minWidth: 100, textAlign: 'center' }}>
              {v}
            </div>
          ))}
        </div>
      </Section>

      <Section title="Font weights">
        <div className="sg-grid">
          {weights.map((w) => (
            <div className="qv-card" key={w.name}>
              <div style={{ fontWeight: w.value, fontSize: 18, marginBottom: 4 }}>Resting Heart Rate</div>
              <div style={{ fontSize: 12, color: 'var(--qv-text-secondary)', fontFamily: 'var(--qv-font-mono)' }}>
                {w.token}: {w.value}
              </div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="Line height & letter spacing">
        <div className="sg-grid">
          {lineHeights.map((l) => (
            <div className="qv-card" key={l.name} style={{ lineHeight: l.value }}>
              <div style={{ fontSize: 13 }}>
                Sleep duration has trended upward over the last seven days, averaging 7h 24m per night.
              </div>
              <div style={{ fontSize: 11, color: 'var(--qv-text-tertiary)', marginTop: 6, fontFamily: 'var(--qv-font-mono)' }}>
                {l.token}: {l.value}
              </div>
            </div>
          ))}
        </div>
      </Section>
    </div>
  )
}
