# Quantivita Desktop — Product Vision & Design Specification

## 1. Product vision

Quantivita Desktop is a personal health and fitness analytics platform that makes Apple Health data accessible through a desktop application or web frontend.

The objective is not simply to recreate Apple Health on a desktop, but to provide a comprehensive environment for exploring, visualizing, combining and understanding personal health data.

Quantivita should bring together data from:

- Apple Health / HealthKit
- Apple Watch
- Quantivita
- Progressa
- Strava
- Potential future integrations

The application should combine the accessibility and visual simplicity of Apple Health with the analytical capabilities of a dedicated data analytics platform.

**Design philosophy: Minimal interface, maximal data depth.**

## 2. Core product pillars

| Pillar | Purpose |
|---|---|
| Connect | Collect and integrate personal health data from multiple sources. |
| Explore | Browse, filter and visualize health data. |
| Understand | Discover trends, patterns and relationships between metrics. |
| Share | Export widgets, workout summaries and visualizations. |

## 3. Application structure

The application should use a persistent left-hand navigation sidebar.

### Navigation

- Overview
- Activity
- Workouts
- Heart
- Energy
- Sleep
- Recovery
- Body
- Nutrition
- Data Explorer
- Settings

The main content area should display the selected domain using a modular grid of statistics, widgets, charts and detailed information.

### Information hierarchy

The application consists of three analytical layers:

1. **Overview:** A high-level summary of personal health and activity.
2. **Domain Analytics:** Detailed analysis of specific health domains.
3. **Data Explorer:** A flexible environment for custom analysis and visualization.

Every statistic or widget should be clickable and lead to a more detailed view.

## 4. Design system

### Visual direction

The interface should feel like a modern, native Apple-inspired desktop application combined with a professional analytics dashboard.

Key characteristics:

- Minimalistic and clean.
- Generous whitespace.
- Neutral white or off-white backgrounds in light mode.
- Subtle borders.
- Rounded cards.
- Minimal shadows.
- Clear typography hierarchy.
- Large, readable numerical values.
- Smaller, muted secondary information.
- Thin, consistent outline icons.
- Restrained use of color.
- Smooth, subtle animations.
- Native-feeling interactions.
- Light and dark mode support.
- Responsive desktop-first layouts.

Avoid:

- Excessive gradients.
- Unnecessary decorative elements.
- Oversized headings.
- Aggressive fitness branding.
- Excessive use of saturated colors.
- Making every card look visually different.
- Unnecessary visual complexity.

### Domain colors

Use consistent accent colors throughout the application.

| Domain | Color | Hex |
|---|---|---|
| Activity | Muted green | #70AD8B |
| Workouts | Muted blue | #608DBB |
| Heart | Soft red | #E36C7A |
| Energy | Warm orange | #E29A4E |
| Sleep | Soft purple | #9893D5 |
| Recovery | Muted teal | #52AAA5 |
| Body | Slate grey | #8192A6 |
| Nutrition | Muted olive | #B3A16B |

Colors should primarily be used for metric values, chart series, icons and subtle highlights. The surrounding interface should remain neutral.

### Typography

Use a modern sans-serif typeface with an Apple-like appearance.

Numerical statistics should have strong visual prominence. Use tabular numerals where appropriate to prevent layout shifts.

### Example overview layout

```text
┌─────────────────┬───────────────────────────────────────────────┐
│ Quantivita      │ Overview                                      │
│                 │ Sunday, December 6                           │
│ Overview        │                                               │
│ Activity        │ ┌─────────────────┐ ┌───────────────────────┐ │
│ Workouts        │ │ Total energy    │ │ Resting heart rate    │ │
│ Heart           │ │ 2,418 kcal      │ │ 54 bpm                │ │
│ Energy          │ └─────────────────┘ └───────────────────────┘ │
│ Sleep           │                                               │
│ Recovery        │ ┌─────────────────┐ ┌───────────────────────┐ │
│ Body            │ │ Steps           │ │ Sleep                 │ │
│ Nutrition       │ │ 8,241           │ │ 7h 24m                │ │
│ Data Explorer   │ └─────────────────┘ └───────────────────────┘ │
│                 │                                               │
│ ─────────────── │ ┌───────────────────────────────────────────┐ │
│ Settings        │ │ Heart rate — Last 24 hours               │ │
│                 │ │                                           │ │
│                 │ │             Line chart                    │ │
│                 │ │                                           │ │
│                 │ └───────────────────────────────────────────┘ │
│                 │                                               │
│                 │ ┌───────────────────────────────────────────┐ │
│                 │ │ Latest workout                            │ │
│                 │ │ Morning Run                               │ │
│                 │ │ 14.30 km     1h 10m       4:56/km         │ │
│                 │ └───────────────────────────────────────────┘ │
└─────────────────┴───────────────────────────────────────────────┘
```

All values above are illustrative.

## 5. Overview

The Overview page is the central dashboard of Quantivita.

It should provide a concise summary of the user's current health, activity and fitness metrics.

### Default widgets

- Total energy expenditure
- Active energy
- Resting energy
- Resting heart rate
- Heart rate variability
- Steps
- Sleep duration
- Latest workout
- Heart rate during the last 24 hours
- VO₂max
- Body weight
- Recovery indicators

### Personalization

Users should be able to:

- Add widgets.
- Remove widgets.
- Reorder widgets.
- Resize widgets.
- Configure individual widgets.
- Select different time periods.
- Create personalized dashboard layouts.
- Reset the dashboard to its default configuration.

## 6. Activity

The Activity domain focuses on daily movement and general physical activity.

### Metrics

- Steps
- Walking distance
- Running distance
- Cycling distance
- Flights climbed
- Exercise minutes
- Stand hours
- Stand minutes
- Activity rings
- Walking speed
- Step length
- Walking asymmetry
- Double support time
- Physical effort

### Visualizations

- Hourly activity distribution
- Daily step counts
- Weekly and monthly trends
- Activity calendar heatmap
- Goal completion
- Personal records
- Historical comparisons
- Rolling averages

## 7. Workouts

The Workouts domain contains all imported workouts and their associated data.

### Workout library

Provide a chronological overview of workouts with:

- Workout type
- Workout title
- Start date and time
- Duration
- Distance
- Active energy
- Total energy, where available
- Average heart rate
- Source application
- Recording device

### Filtering and sorting

- Workout type
- Date range
- Distance
- Duration
- Energy expenditure
- Source
- Heart rate
- Personal records

Provide both card-based and table-based layouts.

### Workout detail page

Every workout should have a dedicated detail page.

The available widgets and metrics should depend on the workout type and available source data.

#### General workout data

- Workout title
- Workout type
- Start and end time
- Elapsed time
- Active duration
- Active calories
- Total calories, where available
- Average heart rate
- Minimum heart rate
- Maximum heart rate
- Heart rate zones
- Heart rate recovery
- Recording device
- Data source
- Associated metadata

#### Running

- GPS route
- Distance
- Average pace
- Pace over time
- Kilometer splits
- Moving time
- Elevation gain and loss
- Elevation profile
- Running power
- Running speed
- Cadence
- Stride length
- Ground contact time
- Vertical oscillation
- Heart rate over time
- Heart rate zones
- Personal records
- Performance trends

#### Cycling

- GPS route
- Distance
- Speed
- Average speed
- Maximum speed
- Elevation
- Power
- Cadence
- Heart rate
- Heart rate zones

#### Strength training

> 2026-12-30: strength progress and plans live in Progressa. Quantivita shows strength
> workouts in the log and in the totals only (`docs/progressa-integration.md` §11).

Integrate exercise-level data from Progressa.

- Exercises
- Sets
- Repetitions
- Weight per set
- Training volume
- Volume per muscle group
- Personal records
- Estimated one-repetition maximum
- Rest times
- Exercise progression
- Heart rate
- Energy expenditure

Quantivita should combine Apple Health workouts, Progressa exercises and corresponding Strava activities into a unified workout representation where they can be reliably matched.

### Workout analytics

- Total workouts
- Total training time
- Training frequency
- Training volume
- Distance per week, month and year
- Workout type distribution
- Performance trends
- Personal records
- Historical workout comparisons

## 8. Heart

The Heart domain should provide comprehensive cardiovascular analytics.

### Metrics

- Heart rate
- Resting heart rate
- Walking heart rate average
- Sleeping heart rate
- Workout heart rate
- Minimum heart rate
- Maximum heart rate
- Average heart rate
- Heart rate variability (SDNN)
- Heart rate recovery
- Cardio fitness / VO₂max
- Blood oxygen saturation
- Respiratory rate
- ECG recordings, where accessible and authorized
- High and low heart rate events
- Irregular rhythm events, where available

Distinguish between native HealthKit measurements and metrics derived by Quantivita.

### Visualizations

- Heart rate throughout the day
- Heart rate range per day
- Resting heart rate trends
- HRV trends
- VO₂max progression
- Heart rate distribution
- Heart rate zones
- Sleeping versus waking heart rate
- Workout versus non-workout heart rate
- Rolling averages
- Historical comparisons

### Metric detail page

Example: Resting Heart Rate

- Latest measurement
- Average
- Minimum
- Maximum
- Trend compared with the previous period
- Historical chart
- Rolling average
- Individual measurements
- Data source information

Supported periods:

- Day
- Week
- Month
- Quarter
- Year
- All time
- Custom date range

## 9. Energy

The Energy domain provides insight into total energy expenditure and energy balance.

### Core metrics

- Active energy expenditure
- Resting energy expenditure
- Total energy expenditure
- Workout-related energy expenditure
- Non-workout active energy expenditure
- Dietary energy intake
- Energy balance
- Average daily energy expenditure
- Cumulative energy deficit or surplus

### Calculations

```text
Total Energy Expenditure = Active Energy + Resting Energy

Energy Balance = Dietary Energy Intake - Total Energy Expenditure
```

Workout energy is generally a component of active energy and must not be added again to total expenditure.

Apple Health resting energy should be treated as an estimated measurement rather than an exact laboratory measurement of basal metabolism.

### Visualizations

- Stacked active versus resting energy charts
- Daily total energy expenditure
- Hourly energy expenditure
- Workout versus non-workout energy expenditure
- Energy intake versus expenditure
- Daily energy balance
- Cumulative energy balance
- Seven-day and thirty-day rolling averages
- Energy balance versus body weight development

## 10. Sleep

The Sleep domain provides insight into sleep quality, duration and consistency.

### Metrics

- Total sleep duration
- Time in bed
- Awake time
- Core sleep
- Deep sleep
- REM sleep
- Sleep start time
- Wake-up time
- Sleep interruptions
- Sleep consistency
- Sleep efficiency
- Sleeping heart rate
- Respiratory rate
- Overnight HRV
- Wrist temperature, where available
- Blood oxygen, where available

### Visualizations

- Sleep stage timeline
- Sleep duration trends
- Sleep stage distribution
- Bedtime and wake-up trends
- Sleep calendar
- Weekly sleep averages
- Sleep consistency
- Sleep versus recovery
- Sleep versus resting heart rate

## 11. Recovery

The Recovery domain combines relevant metrics into an overview of recovery and training readiness.

### Input metrics

- HRV
- Resting heart rate
- Sleep duration
- Sleep consistency
- Respiratory rate
- Recent training volume
- Recent training intensity
- Activity levels
- Historical personal baselines

### Potential derived metrics

- Recovery score
- Training readiness
- Training load
- Acute training load
- Chronic training load
- Deviations from personal baselines

Any derived scores must have transparent calculation methodologies and clearly communicate uncertainty.

Recovery scores should be treated as personal wellness indicators, not medical assessments.

## 12. Body

The Body domain focuses on body composition and physical development.

### Metrics

- Body weight
- Body mass index
- Body fat percentage
- Lean body mass
- Waist circumference
- Height

### Visualizations

- Weight development
- Seven-day rolling average
- Body fat development
- Lean mass development
- Goal progression
- Historical comparisons
- Weight versus energy balance
- Body composition versus strength progression

## 13. Nutrition

The Nutrition domain provides insight into dietary intake using available data sources.

### Metrics

- Total calorie intake
- Protein
- Carbohydrates
- Fat
- Fiber
- Sugar
- Saturated fat
- Sodium
- Water intake
- Vitamins
- Minerals
- Other available nutritional data

### Visualizations

- Daily calorie intake
- Macronutrient distribution
- Nutritional trends
- Goal completion
- Calorie intake versus energy expenditure
- Weekly and monthly averages

## 14. Data Explorer

The Data Explorer is a flexible analytics environment for exploring relationships between health metrics.

It should allow users to construct their own analyses rather than being limited to predefined dashboards.

### Capabilities

- Select one or multiple metrics.
- Select a date range.
- Select aggregation intervals.
- Select visualization types.
- Apply filters.
- Compare different periods.
- Overlay multiple metrics.
- Use secondary chart axes.
- Normalize values for comparisons.
- Calculate rolling averages.
- Explore correlations.
- Create custom calculated metrics.
- Save analyses as widgets.
- Export underlying data.

### Supported aggregations

- Sum
- Average
- Minimum
- Maximum
- Median
- Count
- Latest value
- Rolling average
- Cumulative sum

Aggregation options should depend on the selected metric.

### Supported chart types

- Line chart
- Area chart
- Bar chart
- Stacked bar chart
- Scatter plot
- Histogram
- Donut chart
- Calendar heatmap
- Range chart
- Timeline
- Data table

### Example analyses

- HRV versus sleep duration.
- Resting heart rate versus training load.
- VO₂max versus running pace.
- Energy balance versus weight development.
- Sleep duration versus workout performance.
- Daily steps versus active energy expenditure.
- Strength training volume versus lean body mass.

Correlations should not be presented as evidence of causation.

## 15. Widget system

Widgets should be reusable, configurable components rather than hardcoded elements specific to individual pages.

### Widget types

- Single metric
- Metric with trend indicator
- Sparkline
- Line chart
- Bar chart
- Stacked chart
- Progress indicator
- Activity rings
- Heart rate zones
- Calendar heatmap
- Workout summary
- GPS route
- Sleep timeline
- Multi-metric summary
- Comparison widget

### Widget configuration

Depending on the widget type:

- Metric
- Title
- Time period
- Aggregation
- Chart type
- Accent color
- Size
- Comparison period
- Data source
- Goal or reference value
- Display units

### Standard widget anatomy

- Small icon
- Metric label
- Primary numerical value
- Measurement unit
- Optional trend indicator
- Optional sparkline or chart
- Optional secondary information
- Clickable navigation to a detailed analysis

### Interaction example

A Resting Heart Rate widget displays:

- Resting heart rate
- 54 bpm
- A seven-day sparkline
- Change compared with the previous week

Clicking the widget opens a detailed heart rate analysis page.

## 16. Shareable workout and health widgets

Quantivita should support exporting visually appealing widgets for external use.

Example:

```text
┌─────────────────────────────────────────────┐
│ Nov 28, 2026 · 8:52 AM · Apple Watch        │
│                                             │
│ Morning Run                                 │
│                                             │
│ Distance       Time          Pace           │
│ 14.30 km       1h 10m        4:56 /km       │
└─────────────────────────────────────────────┘
```

### Export capabilities

- PNG export
- Transparent PNG backgrounds
- Light and dark variants
- Translucent glass-style widgets
- Customizable metrics
- Customizable layout
- Configurable dimensions
- Optional workout title
- Optional branding
- Optional GPS route
- Optional heart rate chart
- Optional background photograph

These widgets should be suitable for placing over photographs or sharing on social media, including Instagram, Strava and Substack.

## 17. Global application interactions

Use consistent interaction patterns across all domains.

### Date selection

- Today
- Yesterday
- Last 7 days
- Last 30 days
- Last 90 days
- This month
- This year
- All time
- Custom date range

### Chart interactions

- Hover tooltips
- Zoom
- Pan
- Select individual data points
- Toggle chart series
- Compare periods
- Change aggregation
- View underlying measurements
- Export charts
- Save charts as dashboard widgets

### Data transparency

Where appropriate, users should be able to inspect:

- Original measurement
- Timestamp
- Unit
- Recording device
- Source application
- Whether the value is measured or derived
- Calculation methodology
- Synchronization status

## 18. Preliminary technical architecture

A web-first architecture is currently preferred, with the possibility of packaging the frontend as a native desktop application later.

The existing Quantivita iOS application should remain responsible for accessing Apple Health data through HealthKit.

A web frontend cannot directly access HealthKit.

```text
Apple Watch / Apple Health
           │
           ▼
    Quantivita iOS
           │
    HealthKit synchronization
           │
           ▼
    Quantivita Backend
           ▲
           │
    Progressa / Strava
           │
           ▼
 Quantivita Web / Desktop
```

### Architecture principles

- Reuse the existing Quantivita infrastructure wherever possible.
- Avoid duplicating existing integrations.
- Establish a unified health data model.
- Separate ingestion from analytics and presentation.
- Preserve individual measurements where appropriate.
- Support incremental synchronization.
- Support historical backfills.
- Handle updated and deleted measurements.
- Prevent duplicate records.
- Normalize units.
- Preserve source information.
- Protect sensitive health data.
- Support future integrations.
- Keep analytics logic reusable across platforms.

The final architecture must be determined after inspecting the existing Quantivita codebase and data synchronization mechanisms.

## 19. Health data model

Do not exclusively store aggregated daily totals.

Where appropriate, preserve individual measurements and their metadata.

Conceptual example:

```json
{
  "id": "sample-id",
  "type": "heartRate",
  "value": 64,
  "unit": "bpm",
  "startDate": "2026-12-06T09:30:00Z",
  "endDate": "2026-12-06T09:30:00Z",
  "source": "Apple Watch",
  "device": "Apple Watch",
  "metadata": {}
}
```

The data model should distinguish between:

- Quantity samples
- Category samples
- Workouts
- Workout routes
- Time-series measurements
- Activity summaries
- Derived metrics
- Source metadata
- User-defined goals
- Dashboard configurations

This enables new visualizations and analyses without requiring all historical data to be imported again.

### Data quality considerations

- Duplicate measurements
- Overlapping data sources
- Missing measurements
- Different sampling frequencies
- Time zones
- Daylight saving time
- Unit conversions
- Source prioritization
- Correct aggregation semantics

Missing data must not automatically be interpreted as zero.

## 20. Privacy and security

Health data is sensitive personal information.

The architecture should account for:

- Explicit authorization.
- Secure authentication.
- Encryption in transit.
- Encryption at rest.
- Secure storage.
- Data minimization.
- User-controlled synchronization.
- Revocation of access.
- Data export.
- Data deletion.
- Avoiding sensitive data in logs.
- Apple HealthKit usage and privacy requirements.

The deployment model, including local-only versus cloud storage, remains an open architectural decision.

## 21. Suggested implementation roadmap

### Phase 1 — Foundation

- Review existing Quantivita architecture.
- Determine data availability.
- Establish a desktop/web frontend.
- Implement the design system.
- Implement sidebar navigation.
- Establish secure data access.
- Create the reusable widget system.

### Phase 2 — Core analytics

- Overview
- Activity
- Workouts
- Workout detail pages
- Heart
- Energy
- Historical charts
- Global date filtering

### Phase 3 — Extended health domains

- Sleep
- Recovery
- Body
- Nutrition
- Progressa integration
- Unified workout representation

### Phase 4 — Advanced analytics

- Data Explorer
- Custom dashboards
- Correlation analysis
- Calculated metrics
- Personal baselines
- Advanced workout analytics

### Phase 5 — Personalization and sharing

- Drag-and-drop dashboard customization
- Resizable widgets
- Shareable workout cards
- Transparent PNG exports
- Custom widget configurations
- Desktop application packaging

## 22. Instructions for Claude

Treat this document as an initial product vision and functional specification, not as a finalized implementation plan.

Before implementing anything:

1. Inspect the existing Quantivita codebase.
2. Identify existing architecture, integrations and data models.
3. Determine which Apple Health metrics are already collected.
4. Identify missing synchronization capabilities.
5. Determine how the existing Progressa and Strava integrations can be reused.
6. Propose a suitable frontend and deployment architecture.
7. Identify architectural constraints and risks.
8. Propose a phased implementation plan.
9. Preserve existing functionality.
10. Avoid unnecessary refactoring or duplication.

Prioritize architectural simplicity, reusable components, maintainability and consistent visual design.

Do not attempt to implement the entire product in one change.

The initial priority should be a working, visually polished desktop dashboard with real Quantivita data, followed by progressively deeper analytics.

The intended final product is a comprehensive personal health data platform with an Apple-inspired interface and extensive analytical capabilities.
