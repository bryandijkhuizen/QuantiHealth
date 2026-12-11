import { useState, type ButtonHTMLAttributes, type ReactNode } from 'react'
import { IconSearch } from './icons'

export function Button({
  variant = 'primary',
  children,
  ...rest
}: { variant?: 'primary' | 'secondary' } & ButtonHTMLAttributes<HTMLButtonElement>) {
  return (
    <button className={`qv-btn qv-btn-${variant}`} {...rest}>
      {children}
    </button>
  )
}

export function IconButton({ children, ...rest }: { children: ReactNode } & ButtonHTMLAttributes<HTMLButtonElement>) {
  return (
    <button className="qv-icon-btn" {...rest}>
      {children}
    </button>
  )
}

export function Toggle({ defaultOn = false, disabled }: { defaultOn?: boolean; disabled?: boolean }) {
  const [on, setOn] = useState(defaultOn)
  return (
    <button
      role="switch"
      aria-checked={on}
      disabled={disabled}
      className={`qv-toggle${on ? ' on' : ''}`}
      onClick={() => setOn((v) => !v)}
    >
      <span className="qv-toggle-knob" />
    </button>
  )
}

export function Checkbox({ label, defaultChecked, disabled }: { label: string; defaultChecked?: boolean; disabled?: boolean }) {
  const [checked, setChecked] = useState(!!defaultChecked)
  return (
    <label className="qv-checkbox">
      <input type="checkbox" checked={checked} disabled={disabled} onChange={(e) => setChecked(e.target.checked)} />
      {label}
    </label>
  )
}

export function RadioGroup({ name, options, defaultValue }: { name: string; options: string[]; defaultValue?: string }) {
  const [value, setValue] = useState(defaultValue ?? options[0])
  return (
    <div className="sg-row" style={{ gap: 16 }}>
      {options.map((opt) => (
        <label className="qv-radio" key={opt}>
          <input type="radio" name={name} checked={value === opt} onChange={() => setValue(opt)} />
          {opt}
        </label>
      ))}
    </div>
  )
}

export function Dropdown({ options, disabled }: { options: string[]; disabled?: boolean }) {
  const [value, setValue] = useState(options[0])
  return (
    <select className="qv-select" value={value} disabled={disabled} onChange={(e) => setValue(e.target.value)}>
      {options.map((opt) => (
        <option key={opt} value={opt}>
          {opt}
        </option>
      ))}
    </select>
  )
}

export function SegmentedControl({ options, defaultValue }: { options: string[]; defaultValue?: string }) {
  const [value, setValue] = useState(defaultValue ?? options[0])
  return (
    <div className="qv-segmented" role="tablist">
      {options.map((opt) => (
        <button key={opt} className={value === opt ? 'active' : ''} onClick={() => setValue(opt)} role="tab" aria-selected={value === opt}>
          {opt}
        </button>
      ))}
    </div>
  )
}

export function Tabs({ tabs, defaultTab }: { tabs: { label: string; content: ReactNode }[]; defaultTab?: string }) {
  const [active, setActive] = useState(defaultTab ?? tabs[0]?.label)
  const current = tabs.find((t) => t.label === active)
  return (
    <div>
      <div className="qv-tabs" role="tablist">
        {tabs.map((t) => (
          <button key={t.label} className={active === t.label ? 'active' : ''} onClick={() => setActive(t.label)} role="tab" aria-selected={active === t.label}>
            {t.label}
          </button>
        ))}
      </div>
      <div style={{ paddingTop: 14 }}>{current?.content}</div>
    </div>
  )
}

export function SearchField({ placeholder = 'Search metrics…' }: { placeholder?: string }) {
  const [value, setValue] = useState('')
  return (
    <div className="qv-search">
      <IconSearch />
      <input value={value} onChange={(e) => setValue(e.target.value)} placeholder={placeholder} />
    </div>
  )
}

export function DateRangeSelector({ options = ['Today', '7D', '30D', '90D', '1Y', 'All'], defaultValue = '7D' }: { options?: string[]; defaultValue?: string }) {
  const [value, setValue] = useState(defaultValue)
  return (
    <div className="qv-daterange">
      {options.map((opt) => (
        <button key={opt} className={value === opt ? 'active' : ''} onClick={() => setValue(opt)}>
          {opt}
        </button>
      ))}
    </div>
  )
}
