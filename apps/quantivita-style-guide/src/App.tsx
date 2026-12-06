import { useState } from 'react'
import { NavLink, Route, Routes } from 'react-router-dom'
import { useTheme } from './theme/ThemeContext'
import {
  IconAccessibility,
  IconBrand,
  IconCharts,
  IconColors,
  IconComponents,
  IconIcon,
  IconIntro,
  IconLayouts,
  IconInteraction,
  IconMenu,
  IconMoon,
  IconSpacing,
  IconSun,
  IconSurfaces,
  IconTokens,
  IconType,
  IconWidgets,
} from './components/icons'
import Introduction from './pages/Introduction'
import BrandIdentity from './pages/BrandIdentity'
import Colors from './pages/Colors'
import Typography from './pages/Typography'
import Spacing from './pages/Spacing'
import Surfaces from './pages/Surfaces'
import Iconography from './pages/Iconography'
import Components from './pages/Components'
import Widgets from './pages/Widgets'
import Charts from './pages/Charts'
import Layouts from './pages/Layouts'
import Interaction from './pages/Interaction'
import Accessibility from './pages/Accessibility'
import Tokens from './pages/Tokens'

const nav = [
  { to: '/', label: 'Introduction', icon: IconIntro },
  { to: '/brand', label: 'Brand Identity', icon: IconBrand },
  { to: '/colors', label: 'Colors', icon: IconColors },
  { to: '/typography', label: 'Typography', icon: IconType },
  { to: '/spacing', label: 'Spacing', icon: IconSpacing },
  { to: '/surfaces', label: 'Surfaces & Borders', icon: IconSurfaces },
  { to: '/icons', label: 'Iconography', icon: IconIcon },
  { to: '/components', label: 'Components', icon: IconComponents },
  { to: '/widgets', label: 'Widgets', icon: IconWidgets },
  { to: '/charts', label: 'Charts & Data Viz', icon: IconCharts },
  { to: '/layouts', label: 'Layouts', icon: IconLayouts },
  { to: '/interaction', label: 'Interaction Patterns', icon: IconInteraction },
  { to: '/accessibility', label: 'Accessibility', icon: IconAccessibility },
  { to: '/tokens', label: 'Design Tokens', icon: IconTokens },
]

export default function App() {
  const { theme, toggleTheme } = useTheme()
  const [open, setOpen] = useState(false)

  return (
    <div className="sg-shell">
      {open && <div className="sg-scrim" onClick={() => setOpen(false)} />}
      <aside className={`sg-sidebar${open ? ' open' : ''}`}>
        <div className="sg-brand">
          <img src="/quantivita-icon.png" alt="Quantivita" />
          <span className="sg-brand-text">Quantivita Style Guide</span>
        </div>
        <nav className="sg-nav" onClick={() => setOpen(false)}>
          {nav.map((item) => (
            <NavLink key={item.to} to={item.to} end={item.to === '/'} className={({ isActive }) => `sg-nav-link${isActive ? ' active' : ''}`}>
              <item.icon />
              {item.label}
            </NavLink>
          ))}
        </nav>
        <div className="sg-sidebar-footer">
          <button className="sg-theme-toggle" onClick={toggleTheme} aria-label="Toggle color theme">
            {theme === 'dark' ? 'Dark mode' : 'Light mode'}
            {theme === 'dark' ? <IconMoon width={16} height={16} /> : <IconSun width={16} height={16} />}
          </button>
        </div>
      </aside>
      <main>
        <button className="sg-menu-button" onClick={() => setOpen(true)}>
          <IconMenu width={16} height={16} /> Menu
        </button>
        <div className="sg-main">
          <Routes>
            <Route path="/" element={<Introduction />} />
            <Route path="/brand" element={<BrandIdentity />} />
            <Route path="/colors" element={<Colors />} />
            <Route path="/typography" element={<Typography />} />
            <Route path="/spacing" element={<Spacing />} />
            <Route path="/surfaces" element={<Surfaces />} />
            <Route path="/icons" element={<Iconography />} />
            <Route path="/components" element={<Components />} />
            <Route path="/widgets" element={<Widgets />} />
            <Route path="/charts" element={<Charts />} />
            <Route path="/layouts" element={<Layouts />} />
            <Route path="/interaction" element={<Interaction />} />
            <Route path="/accessibility" element={<Accessibility />} />
            <Route path="/tokens" element={<Tokens />} />
          </Routes>
        </div>
      </main>
    </div>
  )
}
