import { Navigate, Route, Routes } from 'react-router-dom'
import { OverviewPage } from './pages/Overview'
import { SignInPage } from './pages/SignIn'
import { SettingsPage } from './pages/Settings'
import { StubPage } from './pages/StubPage'

function App() {
  return (
    <Routes>
      <Route path="/sign-in" element={<SignInPage />} />
      <Route path="/" element={<OverviewPage />} />
      <Route path="/activity" element={<StubPage domain="activity" title="Activity" accentVar="--qv-domain-activity" />} />
      <Route path="/workouts" element={<StubPage domain="workouts" title="Workouts" accentVar="--qv-domain-workouts" />} />
      <Route path="/heart" element={<StubPage domain="heart" title="Heart" accentVar="--qv-domain-heart" />} />
      <Route path="/energy" element={<StubPage domain="energy" title="Energy" accentVar="--qv-domain-energy" />} />
      <Route path="/sleep" element={<StubPage domain="sleep" title="Sleep" accentVar="--qv-domain-sleep" />} />
      <Route path="/recovery" element={<StubPage domain="recovery" title="Recovery" accentVar="--qv-domain-recovery" />} />
      <Route path="/body" element={<StubPage domain="body" title="Body" accentVar="--qv-domain-body" />} />
      <Route path="/nutrition" element={<StubPage domain="nutrition" title="Nutrition" accentVar="--qv-domain-nutrition" />} />
      <Route path="/data-explorer" element={<StubPage domain="data-explorer" title="Data Explorer" accentVar={null} />} />
      <Route path="/settings" element={<SettingsPage />} />
      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
  )
}

export default App
