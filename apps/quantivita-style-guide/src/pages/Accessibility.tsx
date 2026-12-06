import { useState } from 'react'
import { PageHeader, Section, contrastRatio } from '../components/primitives'
import { Badge } from '../components/feedback'
import { IconDownload, IconHeart } from '../components/icons'
import tokens from '../tokens/tokens.json'

const pairs: [string, string, string][] = [
  ['Text on surface', 'text', 'surface'],
  ['Secondary text on surface', 'textSecondary', 'surface'],
  ['Tertiary text on surface', 'textTertiary', 'surface'],
  ['Accent on surface', 'accent', 'surface'],
  ['Success on surface', 'success', 'surface'],
  ['Error on surface', 'error', 'surface'],
]

function ContrastRow({ scheme }: { scheme: 'light' | 'dark' }) {
  const colors = tokens.color[scheme]
  return (
    <div className="qv-card">
      <div style={{ fontWeight: 600, marginBottom: 8, textTransform: 'capitalize' }}>{scheme}</div>
      {pairs.map(([label, fg, bg]) => {
        const ratio = contrastRatio(colors[fg as keyof typeof colors], colors[bg as keyof typeof colors])
        const pass = ratio >= 4.5
        return (
          <div key={label} className="sg-type-sample">
            <div className="sg-type-meta" style={{ minWidth: 200 }}>
              {label}
            </div>
            <span style={{ color: colors[fg as keyof typeof colors], background: colors[bg as keyof typeof colors], padding: '2px 8px', borderRadius: 4, fontSize: 13 }}>
              Sample text
            </span>
            <span className={ratio >= 4.5 ? 'sg-contrast-pass' : 'sg-contrast-fail'} style={{ marginLeft: 'auto', fontSize: 12 }}>
              {ratio.toFixed(2)}:1 · {pass ? 'AA pass' : 'AA fail (large text / decorative only)'}
            </span>
          </div>
        )
      })}
    </div>
  )
}

export default function Accessibility() {
  const [fontScale, setFontScale] = useState(1)
  const [reducedMotion, setReducedMotion] = useState(false)

  return (
    <div>
      <PageHeader title="Accessibility" subtitle="WCAG 2.2 AA throughout: contrast, keyboard navigation, visible focus, reduced motion and color-independent communication." />

      <Section title="Contrast (WCAG 2.2 AA)" note="4.5:1 minimum for normal text. Tertiary text and the accent color are intentionally reserved for large text, icons or decorative use where the 3:1 large-text threshold applies instead.">
        <div className="sg-grid cols-2">
          <ContrastRow scheme="light" />
          <ContrastRow scheme="dark" />
        </div>
      </Section>

      <Section title="Keyboard navigation & focus" note="Every interactive element is reachable by Tab and shows a visible 2px accent focus ring — try Tab-ing through the controls below.">
        <div className="qv-card sg-row">
          <button className="qv-btn qv-btn-primary">First</button>
          <button className="qv-btn qv-btn-secondary">Second</button>
          <button className="qv-icon-btn" aria-label="Download report">
            <IconDownload />
          </button>
        </div>
      </Section>

      <Section title="Reduced motion" note="Respects prefers-reduced-motion: skeleton shimmer, theme transitions and progress-fill animation durations drop to 0ms automatically. Toggle below to preview.">
        <div className="qv-card">
          <label className="qv-checkbox" style={{ marginBottom: 12 }}>
            <input type="checkbox" checked={reducedMotion} onChange={(e) => setReducedMotion(e.target.checked)} />
            Simulate reduced motion
          </label>
          <div className="qv-skeleton" style={{ width: '50%', height: 16, animation: reducedMotion ? 'none' : undefined }} />
        </div>
      </Section>

      <Section title="Accessible labels" note="Icon-only controls always carry an aria-label; decorative icons carry aria-hidden.">
        <div className="qv-card">
          <code style={{ fontFamily: 'var(--qv-font-mono)', fontSize: 12 }}>
            {'<button class="qv-icon-btn" aria-label="Download report"><IconDownload aria-hidden="true" /></button>'}
          </code>
        </div>
      </Section>

      <Section title="Color-independent communication" note="Status is always paired with an icon or label, never color alone — important for color-vision deficiency.">
        <div className="qv-card sg-row">
          <Badge tone="success">✓ Synced</Badge>
          <Badge tone="error">✕ Failed</Badge>
          <span style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 13 }}>
            <IconHeart style={{ color: 'var(--qv-domain-heart, #E36C7A)' }} width={16} height={16} /> Heart · not color alone
          </span>
        </div>
      </Section>

      <Section title="Dynamic type" note="Metric and body text scale with the user's preferred text size without breaking layout, because widths use flexible units, not fixed pixel boxes.">
        <div className="qv-card">
          <input
            type="range"
            min={0.85}
            max={1.6}
            step={0.05}
            value={fontScale}
            onChange={(e) => setFontScale(Number(e.target.value))}
            style={{ width: 240, marginBottom: 12 }}
          />
          <div style={{ fontSize: 15 * fontScale }}>Resting heart rate trend compared with last week.</div>
          <div className="qv-numeral" style={{ fontSize: 32 * fontScale, fontWeight: 700 }}>
            54 bpm
          </div>
        </div>
      </Section>
    </div>
  )
}
