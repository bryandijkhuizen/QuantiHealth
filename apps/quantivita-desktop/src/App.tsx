import { Navigate, Route, Routes } from 'react-router-dom'
import { ActivityPage } from './pages/Activity'
import { EnergyPage } from './pages/Energy'
import { HeartPage } from './pages/Heart'
import { OverviewPage } from './pages/Overview'
import { SignInPage } from './pages/SignIn'
import { SettingsPage } from './pages/Settings'
import { StubPage } from './pages/StubPage'
import { WorkoutDetailPage } from './pages/WorkoutDetail'
import { WorkoutsPage } from './pages/Workouts'

function App() {
  return (
    <Routes>
      <Route path="/sign-in" element={<SignInPage />} />
      <Route path="/" element={<OverviewPage />} />
      <Route path="/activity" element={<ActivityPage />} />
      <Route path="/workouts" element={<WorkoutsPage />} />
      <Route path="/workouts/:id" element={<WorkoutDetailPage />} />
      <Route path="/heart" element={<HeartPage />} />
      <Route path="/energy" element={<EnergyPage />} />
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
