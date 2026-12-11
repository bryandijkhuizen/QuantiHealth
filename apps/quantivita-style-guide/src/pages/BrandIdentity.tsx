import { PageHeader, Section } from '../components/primitives'

export default function BrandIdentity() {
  return (
    <div>
      <PageHeader title="Brand Identity" subtitle="The Quantivita mark, as shipped on iOS. Reused here, not redrawn." />

      <Section title="App icon">
        <div className="sg-row">
          {[1024, 180, 120, 76].map((size) => (
            <div className="qv-card" key={size} style={{ textAlign: 'center' }}>
              <img
                src="/quantivita-icon.png"
                width={Math.min(size, 96)}
                height={Math.min(size, 96)}
                style={{ borderRadius: 16 }}
                alt={`Quantivita icon at ${size}px`}
              />
              <div style={{ marginTop: 8, fontSize: 12, color: 'var(--qv-text-secondary)' }}>{size}×{size}</div>
            </div>
          ))}
        </div>
      </Section>

      <Section
        title="Wordmark"
        note="No separate logo asset exists in the codebase beyond the app icon. The wordmark is the app name set in the system typeface — do not redraw or reinterpret it as a graphic logo."
      >
        <div className="qv-card sg-row" style={{ alignItems: 'center', gap: 12 }}>
          <img src="/quantivita-icon.png" width={32} height={32} style={{ borderRadius: 8 }} alt="Quantivita" />
          <span style={{ fontSize: 24, fontWeight: 700, letterSpacing: 'var(--qv-letter-spacing-tight)' }}>Quantivita</span>
        </div>
      </Section>

      <Section title="Clear space & minimum size" note="Keep at least a 1x icon-height margin of clear space around the mark. Do not render the icon below 24px.">
        <div className="qv-card" style={{ display: 'inline-flex', padding: 32, background: 'var(--qv-sidebar-bg)' }}>
          <div style={{ padding: 32, border: '1px dashed var(--qv-border)', borderRadius: 16 }}>
            <img src="/quantivita-icon.png" width={48} height={48} style={{ borderRadius: 10 }} alt="Quantivita with clear space" />
          </div>
        </div>
      </Section>

      <Section title="Usage">
        <div className="sg-grid cols-2">
          <div className="qv-card">
            <div style={{ fontWeight: 600, color: 'var(--qv-success)', marginBottom: 6 }}>Do</div>
            <ul style={{ margin: 0, paddingLeft: 18, fontSize: 13, color: 'var(--qv-text-secondary)', lineHeight: 1.7 }}>
              <li>Use the icon at its native aspect ratio and corner radius.</li>
              <li>Pair the wordmark with the system font stack, never a substitute typeface.</li>
            </ul>
          </div>
          <div className="qv-card">
            <div style={{ fontWeight: 600, color: 'var(--qv-error)', marginBottom: 6 }}>Don't</div>
            <ul style={{ margin: 0, paddingLeft: 18, fontSize: 13, color: 'var(--qv-text-secondary)', lineHeight: 1.7 }}>
              <li>Don't recolor, rotate, add shadows to, or crop the app icon.</li>
              <li>Don't invent a new logo mark — this icon is the only brand asset.</li>
            </ul>
          </div>
        </div>
      </Section>
    </div>
  )
}
