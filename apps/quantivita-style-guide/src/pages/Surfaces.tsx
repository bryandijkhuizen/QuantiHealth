import { PageHeader, Section } from '../components/primitives'

export default function Surfaces() {
  return (
    <div>
      <PageHeader title="Surfaces & Borders" subtitle="Minimal shadows, 1px borders and rounded cards define elevation — not drop shadows." />

      <Section title="Elevation levels">
        <div className="sg-row">
          <div className="qv-card" style={{ boxShadow: 'none' }}>
            <div style={{ fontWeight: 600, marginBottom: 4 }}>Flat</div>
            <div style={{ fontSize: 12, color: 'var(--qv-text-secondary)' }}>border only, no shadow</div>
          </div>
          <div className="qv-card" style={{ boxShadow: 'var(--qv-shadow-sm)' }}>
            <div style={{ fontWeight: 600, marginBottom: 4 }}>Resting</div>
            <div style={{ fontSize: 12, color: 'var(--qv-text-secondary)' }}>--qv-shadow-sm · default card</div>
          </div>
          <div className="qv-card" style={{ boxShadow: 'var(--qv-shadow-md)' }}>
            <div style={{ fontWeight: 600, marginBottom: 4 }}>Raised</div>
            <div style={{ fontSize: 12, color: 'var(--qv-text-secondary)' }}>--qv-shadow-md · hover, dialog, popover</div>
          </div>
        </div>
      </Section>

      <Section title="Borders" note="A single 1px --qv-border separates every surface from its background. Never use color alone to imply elevation.">
        <div className="sg-row">
          <div style={{ width: 160, height: 80, background: 'var(--qv-surface)', border: '1px solid var(--qv-border)', borderRadius: 'var(--qv-radius-lg)' }} />
          <div style={{ width: 160, height: 80, background: 'var(--qv-sidebar-bg)', border: '1px solid var(--qv-border)', borderRadius: 'var(--qv-radius-lg)' }} />
          <div style={{ width: 160, height: 80, background: 'var(--qv-sidebar-active-bg)', border: '1px solid var(--qv-border)', borderRadius: 'var(--qv-radius-lg)' }} />
        </div>
      </Section>

      <Section title="Corner radius in context">
        <div className="sg-grid">
          <div className="qv-card" style={{ borderRadius: 'var(--qv-radius-sm)' }}>sm · inputs, buttons, badges</div>
          <div className="qv-card" style={{ borderRadius: 'var(--qv-radius-md)' }}>md · code blocks, swatches</div>
          <div className="qv-card" style={{ borderRadius: 'var(--qv-radius-lg)' }}>lg · cards, widgets (default)</div>
          <div className="qv-card" style={{ borderRadius: 'var(--qv-radius-xl)' }}>xl · dialogs, share cards</div>
        </div>
      </Section>
    </div>
  )
}
