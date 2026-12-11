import { CodeBlock, PageHeader, Section } from '../components/primitives'
import tokens from '../tokens/tokens.json'

export default function Spacing() {
  return (
    <div>
      <PageHeader title="Spacing" subtitle="A 4px-based scale drives every margin, padding and grid gap, plus the corner-radius and breakpoint scales." />

      <Section title="Spacing scale" note="--qv-spacing-{step}, step = px ÷ 4.">
        <div className="qv-card">
          {Object.entries(tokens.spacing).map(([step, px]) => (
            <div className="sg-type-sample" key={step}>
              <div className="sg-type-meta">--qv-spacing-{step}</div>
              <div style={{ height: 14, width: px as number, background: 'var(--qv-accent)', borderRadius: 3 }} />
              <div style={{ marginLeft: 'auto', fontSize: 12, color: 'var(--qv-text-secondary)' }} className="qv-numeral">
                {px as number}px
              </div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="Corner radius">
        <div className="sg-row">
          {Object.entries(tokens.radius).map(([name, px]) => (
            <div key={name} className="qv-card" style={{ textAlign: 'center', width: 110 }}>
              <div style={{ height: 60, background: 'var(--qv-sidebar-active-bg)', borderRadius: Math.min(px as number, 30) }} />
              <div style={{ marginTop: 8, fontSize: 12 }}>--qv-radius-{name}</div>
              <div className="qv-numeral" style={{ fontSize: 12, color: 'var(--qv-text-secondary)' }}>
                {px as number}px
              </div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="Breakpoints" note="Desktop-first; the sidebar collapses behind a menu button below --qv-breakpoint-lg.">
        <div className="qv-card">
          {Object.entries(tokens.breakpoint).map(([name, px]) => (
            <div className="sg-type-sample" key={name}>
              <div className="sg-type-meta">--qv-breakpoint-{name}</div>
              <div className="qv-numeral">{px as number}px and up</div>
            </div>
          ))}
        </div>
      </Section>

      <Section title="Card & sidebar dimensions">
        <CodeBlock
          label="Layout dimensions"
          code={`sidebar width: 260px\ncard padding: var(--qv-spacing-5)  /* 20px */\ncard radius:  var(--qv-radius-lg)  /* 16px */\nwidget gap:   var(--qv-spacing-4)  /* 16px */`}
        />
      </Section>
    </div>
  )
}
