import { createContext, useCallback, useContext, useState, type ReactNode } from 'react'
import { IconCopy, IconCheck } from './icons'

// ---------- Copy-to-clipboard toast, shared across the app ----------

const ToastContext = createContext<((message: string) => void) | null>(null)

export function ToastProvider({ children }: { children: ReactNode }) {
  const [message, setMessage] = useState<string | null>(null)

  const show = useCallback((msg: string) => {
    setMessage(msg)
    window.clearTimeout((show as unknown as { t?: number }).t)
    ;(show as unknown as { t?: number }).t = window.setTimeout(() => setMessage(null), 1600)
  }, [])

  return (
    <ToastContext.Provider value={show}>
      {children}
      {message && <div className="sg-copy-toast">{message}</div>}
    </ToastContext.Provider>
  )
}

export function useCopy() {
  const show = useContext(ToastContext)
  return useCallback(
    (value: string, label = 'Copied') => {
      navigator.clipboard?.writeText(value).catch(() => {})
      show?.(`${label} copied`)
    },
    [show],
  )
}

// ---------- Page / section headers ----------

export function PageHeader({ title, subtitle }: { title: string; subtitle: string }) {
  return (
    <div className="sg-page-header">
      <h1 className="sg-page-title">{title}</h1>
      <p className="sg-page-subtitle">{subtitle}</p>
    </div>
  )
}

export function Section({ title, note, children }: { title: string; note?: string; children: ReactNode }) {
  return (
    <section className="sg-section">
      <h2 className="sg-section-title">{title}</h2>
      {note && <p className="sg-section-note">{note}</p>}
      {children}
    </section>
  )
}

// ---------- Color utilities ----------

export function hexToRgb(hex: string): [number, number, number] {
  const h = hex.replace('#', '')
  return [parseInt(h.slice(0, 2), 16), parseInt(h.slice(2, 4), 16), parseInt(h.slice(4, 6), 16)]
}

/** Relative luminance (WCAG) for contrast ratio calculations. */
function srgbChannel(c: number) {
  const v = c / 255
  return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
}

export function relativeLuminance(hex: string) {
  const [r, g, b] = hexToRgb(hex)
  return 0.2126 * srgbChannel(r) + 0.7152 * srgbChannel(g) + 0.0722 * srgbChannel(b)
}

export function contrastRatio(hexA: string, hexB: string) {
  const l1 = relativeLuminance(hexA)
  const l2 = relativeLuminance(hexB)
  const lighter = Math.max(l1, l2)
  const darker = Math.min(l1, l2)
  return (lighter + 0.05) / (darker + 0.05)
}

// ---------- Color swatch ----------

export function Swatch({ name, hex, on, contrastKind = 'none' }: { name: string; hex: string; on?: string; contrastKind?: 'text' | 'large' | 'none' }) {
  const copy = useCopy()
  const [r, g, b] = hexToRgb(hex)
  const bgFor = on ?? '#ffffff'
  const ratio = contrastRatio(hex, bgFor)
  const threshold = contrastKind === 'text' ? 4.5 : 3
  const pass = ratio >= threshold
  return (
    <button className="sg-swatch" onClick={() => copy(hex, name)} title="Click to copy hex">
      <div className="sg-swatch-color" style={{ background: hex }} />
      <div className="sg-swatch-body">
        <div className="sg-swatch-name">{name}</div>
        <div className="sg-swatch-value">
          {hex.toUpperCase()} · rgb({r}, {g}, {b})
        </div>
        {contrastKind !== 'none' && (
          <div className="sg-swatch-value">
            {ratio.toFixed(2)}:1 vs surface ·{' '}
            <span className={pass ? 'sg-contrast-pass' : 'sg-contrast-fail'}>
              {pass ? `AA pass (${contrastKind === 'text' ? 'text' : 'large text/icon'})` : `below ${threshold}:1`}
            </span>
          </div>
        )}
      </div>
    </button>
  )
}

// ---------- Copyable code block ----------

export function CodeBlock({ code, label = 'Code' }: { code: string; label?: string }) {
  const copy = useCopy()
  const [copied, setCopied] = useState(false)
  return (
    <div className="sg-code">
      <button
        className="qv-icon-btn sg-code-copy"
        onClick={() => {
          copy(code, label)
          setCopied(true)
          window.setTimeout(() => setCopied(false), 1200)
        }}
        aria-label={`Copy ${label}`}
      >
        {copied ? <IconCheck /> : <IconCopy />}
      </button>
      <code>{code}</code>
    </div>
  )
}

// ---------- Component gallery entry ----------

export function ComponentDemo({
  name,
  usage,
  tokensUsed,
  preview,
  code,
  swiftCode,
}: {
  name: string
  usage: string
  tokensUsed?: string[]
  preview: ReactNode
  code: string
  swiftCode?: string
}) {
  const [tab, setTab] = useState<'preview' | 'web' | 'swift'>('preview')
  return (
    <div className="qv-card" style={{ marginBottom: 16 }}>
      <div className="sg-row" style={{ justifyContent: 'space-between', alignItems: 'flex-start', marginBottom: 10 }}>
        <div>
          <div style={{ fontWeight: 600, fontSize: 15 }}>{name}</div>
          <div style={{ fontSize: 12, color: 'var(--qv-text-secondary)', maxWidth: 520 }}>{usage}</div>
        </div>
        <div className="qv-segmented">
          <button className={tab === 'preview' ? 'active' : ''} onClick={() => setTab('preview')}>
            Preview
          </button>
          <button className={tab === 'web' ? 'active' : ''} onClick={() => setTab('web')}>
            Web
          </button>
          {swiftCode && (
            <button className={tab === 'swift' ? 'active' : ''} onClick={() => setTab('swift')}>
              SwiftUI
            </button>
          )}
        </div>
      </div>
      {tab === 'preview' && (
        <div style={{ padding: '18px 4px', display: 'flex', flexWrap: 'wrap', gap: 14, alignItems: 'center' }}>{preview}</div>
      )}
      {tab === 'web' && <CodeBlock code={code} label={name} />}
      {tab === 'swift' && swiftCode && <CodeBlock code={swiftCode} label={`${name} (SwiftUI)`} />}
      {tokensUsed && (
        <div className="sg-row" style={{ marginTop: 10, gap: 6 }}>
          {tokensUsed.map((t) => (
            <span key={t} style={{ fontSize: 11, fontFamily: 'var(--qv-font-mono)', color: 'var(--qv-text-tertiary)', background: 'var(--qv-sidebar-active-bg)', padding: '2px 8px', borderRadius: 999 }}>
              {t}
            </span>
          ))}
        </div>
      )}
    </div>
  )
}
