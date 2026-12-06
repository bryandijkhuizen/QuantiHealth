import { ComponentDemo, PageHeader, Section } from '../components/primitives'
import { Button, Checkbox, DateRangeSelector, Dropdown, IconButton, RadioGroup, SearchField, SegmentedControl, Tabs, Toggle } from '../components/controls'
import { Badge, DialogDemo, EmptyState, ErrorState, Notification, PopoverDemo, Skeleton, Tooltip } from '../components/feedback'
import { DataTable } from '../components/table'
import { IconDownload, IconHeart, IconOverview } from '../components/icons'
import { workoutsTable } from '../data/sampleData'

export default function Components() {
  return (
    <div>
      <PageHeader title="Components" subtitle="Live, interactive building blocks. Every default, hover, active, focus, selected, disabled and loading state is real — try them." />

      <Section title="Buttons">
        <ComponentDemo
          name="Button"
          usage="Primary for the single main action in a view; secondary for everything else. Disabled state removes affordance entirely rather than dimming an active-looking button."
          tokensUsed={['--qv-accent', '--qv-radius-sm', '--qv-font-weight-medium']}
          preview={
            <>
              <Button variant="primary">Save changes</Button>
              <Button variant="secondary">Cancel</Button>
              <Button variant="primary" disabled>
                Disabled
              </Button>
            </>
          }
          code={`<button class="qv-btn qv-btn-primary">Save changes</button>\n<button class="qv-btn qv-btn-secondary">Cancel</button>\n<button class="qv-btn qv-btn-primary" disabled>Disabled</button>`}
          swiftCode={`Button("Save changes") { save() }\n    .buttonStyle(.borderedProminent)\n    .tint(QVColor.accent)`}
        />
        <ComponentDemo
          name="Icon button"
          usage="A square, borderless-by-default tap target for a single glyph action — widget options, close, download."
          preview={
            <>
              <IconButton aria-label="Download">
                <IconDownload />
              </IconButton>
              <IconButton aria-label="Favorite">
                <IconHeart />
              </IconButton>
            </>
          }
          code={`<button class="qv-icon-btn" aria-label="Download"><IconDownload /></button>`}
        />
      </Section>

      <Section title="Selection controls">
        <ComponentDemo
          name="Toggle"
          usage="An immediate on/off setting, such as a chart overlay or notification preference. Changes apply instantly — no separate save step."
          tokensUsed={['--qv-accent', '--qv-radius-full']}
          preview={
            <>
              <Toggle defaultOn />
              <Toggle />
              <Toggle disabled />
            </>
          }
          code={`<button role="switch" aria-checked="true" class="qv-toggle on"><span class="qv-toggle-knob" /></button>`}
          swiftCode={`Toggle("Show HRV overlay", isOn: $showOverlay)\n    .tint(QVColor.accent)`}
        />
        <ComponentDemo
          name="Checkbox"
          usage="Independent, multi-select options — e.g. choosing which metrics appear in Data Explorer."
          preview={
            <>
              <Checkbox label="Resting heart rate" defaultChecked />
              <Checkbox label="HRV" />
              <Checkbox label="VO₂max" disabled />
            </>
          }
          code={`<label class="qv-checkbox"><input type="checkbox" checked /> Resting heart rate</label>`}
        />
        <ComponentDemo
          name="Radio group"
          usage="Mutually exclusive choice among a short list, e.g. unit system."
          preview={<RadioGroup name="units" options={['Metric', 'Imperial']} />}
          code={`<label class="qv-radio"><input type="radio" name="units" checked /> Metric</label>`}
        />
        <ComponentDemo
          name="Dropdown"
          usage="A single choice from a longer list where showing every option inline isn't practical."
          preview={
            <>
              <Dropdown options={['Last 7 days', 'Last 30 days', 'Last 90 days', 'This year']} />
              <Dropdown options={['Metric', 'Imperial']} disabled />
            </>
          }
          code={`<select class="qv-select"><option>Last 7 days</option>…</select>`}
        />
        <ComponentDemo
          name="Segmented control"
          usage="2–4 closely related view modes, all visible at once — chart type, table vs. cards."
          tokensUsed={['--qv-sidebar-active-bg', '--qv-shadow-sm']}
          preview={<SegmentedControl options={['Day', 'Week', 'Month']} />}
          code={`<div class="qv-segmented"><button class="active">Day</button><button>Week</button><button>Month</button></div>`}
        />
        <ComponentDemo
          name="Date range selector"
          usage="The global date-range control used across every domain page and widget configuration."
          preview={<DateRangeSelector />}
          code={`<div class="qv-daterange"><button class="active">7D</button>…</div>`}
        />
      </Section>

      <Section title="Navigation">
        <ComponentDemo
          name="Tabs"
          usage="Switch between peer views within the same context, e.g. a workout's Summary / Splits / Route tabs."
          preview={
            <Tabs
              tabs={[
                { label: 'Summary', content: <span style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>8.2 km in 41:12, average HR 148 bpm.</span> },
                { label: 'Splits', content: <span style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>Kilometer splits table.</span> },
                { label: 'Route', content: <span style={{ fontSize: 13, color: 'var(--qv-text-secondary)' }}>GPS route map.</span> },
              ]}
            />
          }
          code={`<div class="qv-tabs"><button class="active">Summary</button><button>Splits</button><button>Route</button></div>`}
        />
        <ComponentDemo
          name="Sidebar nav item"
          usage="Persistent left-hand navigation. Active state uses a filled background, never color alone."
          preview={
            <div style={{ width: 200, background: 'var(--qv-sidebar-bg)', border: '1px solid var(--qv-border)', borderRadius: 12, padding: 8 }}>
              <div className="sg-nav-link active">
                <IconOverview /> Overview
              </div>
              <div className="sg-nav-link">
                <IconHeart /> Heart
              </div>
            </div>
          }
          code={`<a class="sg-nav-link active"><IconOverview /> Overview</a>`}
        />
        <ComponentDemo
          name="Search field"
          usage="Filtering a long list — metrics in Data Explorer, workouts in the library."
          preview={<SearchField />}
          code={`<div class="qv-search"><IconSearch /><input placeholder="Search metrics…" /></div>`}
        />
      </Section>

      <Section title="Feedback">
        <ComponentDemo
          name="Tooltip"
          usage="Supplemental context on hover/focus — a chart data point, a truncated label, an icon-only control."
          preview={
            <Tooltip label="54 bpm · Dec 6, 6:12 AM">
              <Button variant="secondary">Hover me</Button>
            </Tooltip>
          }
          code={`<span class="qv-tooltip-wrap" tabindex="0">Hover me<span class="qv-tooltip" role="tooltip">54 bpm · Dec 6, 6:12 AM</span></span>`}
        />
        <ComponentDemo
          name="Badge"
          usage="A compact status or category label inside a card or table row — never the only way a status is communicated (see Accessibility)."
          preview={
            <>
              <Badge tone="neutral">Draft</Badge>
              <Badge tone="success">Synced</Badge>
              <Badge tone="warning">Stale</Badge>
              <Badge tone="error">Failed</Badge>
              <Badge tone="info">New</Badge>
            </>
          }
          code={`<span class="qv-badge qv-badge-success">Synced</span>`}
        />
        <ComponentDemo
          name="Notification"
          usage="A persistent, inline message about sync status, a completed export, or a data-source issue."
          preview={
            <div style={{ display: 'flex', flexDirection: 'column', gap: 10, width: '100%' }}>
              <Notification tone="success" title="Sync complete" body="412 new samples imported from Apple Health." />
              <Notification tone="warning" title="Strava token expiring" body="Reconnect within 3 days to keep syncing cycling activities." />
              <Notification tone="error" title="Import failed" body="Could not reach the Progressa API. Retrying automatically." />
            </div>
          }
          code={`<div class="qv-notification success"><IconCheck />…</div>`}
        />
        <ComponentDemo
          name="Dialog"
          usage="A focused, blocking decision — confirming a destructive action. Always offer Cancel as the secondary action."
          preview={<DialogDemo />}
          code={`<div class="qv-dialog-scrim"><div class="qv-dialog" role="dialog" aria-modal="true">…</div></div>`}
        />
        <ComponentDemo
          name="Popover"
          usage="A small, anchored menu of actions for a specific element — widget options, a chart's export menu."
          preview={<PopoverDemo />}
          code={`<div class="qv-popover-wrap"><button>Widget options</button><div class="qv-popover" role="menu">…</div></div>`}
        />
        <ComponentDemo
          name="Loading skeleton"
          usage="Placeholder for a widget or table row while data loads. Respects prefers-reduced-motion by disabling the shimmer."
          preview={
            <div style={{ display: 'flex', flexDirection: 'column', gap: 8, width: 220 }}>
              <Skeleton height={14} width="60%" />
              <Skeleton height={28} width="40%" />
              <Skeleton height={28} width="100%" />
            </div>
          }
          code={`<div class="qv-skeleton" style="width:60%;height:14px"></div>`}
        />
        <ComponentDemo
          name="Empty state"
          usage="A domain or widget with no data yet — always explain why and what to do next, never just blank space."
          preview={<EmptyState />}
          code={`<div class="qv-empty-state"><IconEmptyBox /><div class="qv-empty-state-title">No workouts yet</div>…</div>`}
        />
        <ComponentDemo
          name="Error state"
          usage="A chart or widget that failed to load. Distinguish clearly from an empty state — this is a failure, not an absence of data."
          preview={<ErrorState />}
          code={`<div class="qv-error-state"><IconAlertCircle />…</div>`}
        />
      </Section>

      <Section title="Structure">
        <ComponentDemo
          name="Section header"
          usage="Groups related widgets or settings under a short, descriptive title with an optional one-line note — used throughout every domain page, including this guide."
          preview={
            <div style={{ width: '100%' }}>
              <div className="sg-section-title" style={{ fontSize: 16 }}>
                Heart rate trends
              </div>
              <div className="sg-section-note">Resting, walking and workout heart rate over the selected range.</div>
            </div>
          }
          code={`<h2 class="sg-section-title">Heart rate trends</h2>\n<p class="sg-section-note">Resting, walking and workout heart rate over the selected range.</p>`}
        />
      </Section>

      <Section title="Data">
        <ComponentDemo
          name="Data table"
          usage="Dense, sortable records — the Workout library's table view, Data Explorer's raw-data inspector."
          preview={
            <DataTable
              columns={[
                { key: 'date', label: 'Date' },
                { key: 'type', label: 'Type' },
                { key: 'title', label: 'Title' },
                { key: 'distance', label: 'Distance' },
                { key: 'duration', label: 'Duration' },
                { key: 'energy', label: 'Energy' },
                { key: 'avgHr', label: 'Avg HR' },
              ]}
              rows={workoutsTable}
            />
          }
          code={`<table class="qv-table"><thead>…</thead><tbody>…</tbody></table>`}
        />
      </Section>
    </div>
  )
}
