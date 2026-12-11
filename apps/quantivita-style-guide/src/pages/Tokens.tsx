import { CodeBlock, PageHeader, Section, useCopy } from '../components/primitives'
import { Button } from '../components/controls'
import { IconDownload } from '../components/icons'
import tokens from '../tokens/tokens.json'

function DownloadRow() {
  return (
    <div className="sg-row">
      <a href="/tokens/tokens.json" download>
        <Button variant="secondary">
          <IconDownload width={15} height={15} /> tokens.json
        </Button>
      </a>
      <a href="/tokens/tokens.css" download>
        <Button variant="secondary">
          <IconDownload width={15} height={15} /> tokens.css
        </Button>
      </a>
      <a href="/tokens/tokens.swift" download>
        <Button variant="secondary">
          <IconDownload width={15} height={15} /> tokens.swift
        </Button>
      </a>
    </div>
  )
}

export default function Tokens() {
  const copy = useCopy()
  return (
    <div>
      <PageHeader
        title="Design Tokens"
        subtitle="One canonical source — src/tokens/tokens.json — generates the CSS custom properties and SwiftUI mapping below. Every page in this guide reads from these same values; there is no duplicate, independent definition anywhere."
      />

      <Section title="Download">
        <DownloadRow />
      </Section>

      <Section title="JSON — canonical source" note="Edit this file, then run `npm run tokens` to regenerate tokens.css and tokens.swift.">
        <div className="sg-code" style={{ maxHeight: 320 }}>
          <button className="qv-icon-btn sg-code-copy" onClick={() => copy(JSON.stringify(tokens, null, 2), 'tokens.json')}>
            <IconDownload width={14} height={14} />
          </button>
          <code>{JSON.stringify(tokens, null, 2)}</code>
        </div>
      </Section>

      <Section title="CSS custom properties" note="Generated — consumed by every component in this guide via var(--qv-*).">
        <CodeBlock
          label="tokens.css excerpt"
          code={`:root {\n  --qv-bg: ${tokens.color.light.bg};\n  --qv-surface: ${tokens.color.light.surface};\n  --qv-text: ${tokens.color.light.text};\n  --qv-accent: ${tokens.color.light.accent};\n  --qv-domain-heart: ${tokens.domain.heart.toLowerCase()};\n  --qv-radius-lg: ${tokens.radius.lg}px;\n  --qv-spacing-4: ${tokens.spacing['4']}px;\n  /* …full file at /tokens/tokens.css */\n}\n\n:root[data-theme='dark'] {\n  --qv-bg: ${tokens.color.dark.bg};\n  --qv-text: ${tokens.color.dark.text};\n  /* … */\n}`}
        />
      </Section>

      <Section title="SwiftUI mapping" note="Generated — matches the web tokens 1:1, including a light/dark Color(light:dark:) helper.">
        <CodeBlock
          label="tokens.swift excerpt"
          code={`enum QVColor {\n    static let accent = Color(light: /* ${tokens.color.light.accent} */, dark: /* ${tokens.color.dark.accent} */)\n    static let text = Color(light: /* ${tokens.color.light.text} */, dark: /* ${tokens.color.dark.text} */)\n}\n\nenum QVDomainColor {\n    static let heart = Color(/* ${tokens.domain.heart} */)\n}\n\n// full file at /tokens/tokens.swift`}
        />
      </Section>

      <Section title="Token categories">
        <div className="sg-grid">
          {[
            ['Color', `${Object.keys(tokens.color.light).length} semantic × 2 themes`],
            ['Domain', `${Object.keys(tokens.domain).length} health domains`],
            ['Radius', `${Object.keys(tokens.radius).length} steps`],
            ['Spacing', `${Object.keys(tokens.spacing).length} steps, 4px base`],
            ['Typography', `${Object.keys(tokens.font.size).length} sizes, ${Object.keys(tokens.font.weight).length} weights`],
            ['Motion', `${Object.keys(tokens.motion.duration).length} durations`],
          ].map(([name, desc]) => (
            <div className="qv-card" key={name}>
              <div style={{ fontWeight: 600 }}>{name}</div>
              <div style={{ fontSize: 12, color: 'var(--qv-text-secondary)' }}>{desc}</div>
            </div>
          ))}
        </div>
      </Section>
    </div>
  )
}
