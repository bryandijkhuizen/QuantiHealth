import { useState, type ReactNode } from 'react'
import { IconAlertCircle, IconCheck, IconEmptyBox, IconInfo, IconWarning } from './icons'
import { Button } from './controls'

export function Tooltip({ label, children }: { label: string; children: ReactNode }) {
  return (
    <span className="qv-tooltip-wrap" tabIndex={0}>
      {children}
      <span className="qv-tooltip" role="tooltip">
        {label}
      </span>
    </span>
  )
}

export function Badge({ tone = 'neutral', children }: { tone?: 'neutral' | 'success' | 'warning' | 'error' | 'info'; children: ReactNode }) {
  return <span className={`qv-badge qv-badge-${tone}`}>{children}</span>
}

const notifIcon = { success: IconCheck, warning: IconWarning, error: IconAlertCircle, info: IconInfo }

export function Notification({ tone, title, body }: { tone: 'success' | 'warning' | 'error' | 'info'; title: string; body: string }) {
  const Icon = notifIcon[tone]
  return (
    <div className={`qv-notification ${tone}`}>
      <Icon style={{ color: `var(--qv-${tone})` }} />
      <div>
        <div className="qv-notification-title">{title}</div>
        <div className="qv-notification-body">{body}</div>
      </div>
    </div>
  )
}

export function DialogDemo() {
  const [open, setOpen] = useState(false)
  return (
    <>
      <Button onClick={() => setOpen(true)}>Open dialog</Button>
      {open && (
        <div className="qv-dialog-scrim" onClick={() => setOpen(false)}>
          <div className="qv-dialog" onClick={(e) => e.stopPropagation()} role="dialog" aria-modal="true" aria-labelledby="sg-dialog-title">
            <div className="qv-dialog-title" id="sg-dialog-title">
              Delete this widget?
            </div>
            <div className="qv-dialog-body">This removes it from your dashboard. You can add it back from the widget library at any time.</div>
            <div className="qv-dialog-actions">
              <Button variant="secondary" onClick={() => setOpen(false)}>
                Cancel
              </Button>
              <Button variant="primary" onClick={() => setOpen(false)}>
                Delete
              </Button>
            </div>
          </div>
        </div>
      )}
    </>
  )
}

export function PopoverDemo() {
  const [open, setOpen] = useState(false)
  return (
    <div className="qv-popover-wrap">
      <Button variant="secondary" onClick={() => setOpen((v) => !v)}>
        Widget options
      </Button>
      {open && (
        <div className="qv-popover" role="menu">
          <div className="sg-nav-link" role="menuitem">
            Resize
          </div>
          <div className="sg-nav-link" role="menuitem">
            Change accent
          </div>
          <div className="sg-nav-link" role="menuitem">
            Remove
          </div>
        </div>
      )}
    </div>
  )
}

export function Skeleton({ width = '100%', height = 16 }: { width?: number | string; height?: number }) {
  return <div className="qv-skeleton" style={{ width, height }} />
}

export function EmptyState({ title = 'No workouts yet', body = 'Connect a data source to see your activity here.' }: { title?: string; body?: string }) {
  return (
    <div className="qv-empty-state">
      <IconEmptyBox />
      <div className="qv-empty-state-title">{title}</div>
      <div>{body}</div>
    </div>
  )
}

export function ErrorState({ title = 'Could not load this chart', body = 'Check your connection and try again.' }: { title?: string; body?: string }) {
  return (
    <div className="qv-error-state">
      <IconAlertCircle />
      <div className="qv-error-state-title">{title}</div>
      <div>{body}</div>
    </div>
  )
}
