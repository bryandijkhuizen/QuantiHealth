// Thin, consistent outline icon set (1.6px stroke, 24x24 viewBox), matching the
// vision doc's "thin, consistent outline icons" direction. Kept dependency-free.
import type { SVGProps } from 'react'

type IconProps = SVGProps<SVGSVGElement>

function base(children: React.ReactNode, props: IconProps) {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={1.6} strokeLinecap="round" strokeLinejoin="round" {...props}>
      {children}
    </svg>
  )
}

export const IconOverview = (p: IconProps) => base(<><rect x="3" y="3" width="7" height="9" rx="1.5" /><rect x="14" y="3" width="7" height="5" rx="1.5" /><rect x="14" y="12" width="7" height="9" rx="1.5" /><rect x="3" y="16" width="7" height="5" rx="1.5" /></>, p)
export const IconActivity = (p: IconProps) => base(<path d="M3 12h4l2 7 4-14 2 7h6" />, p)
export const IconWorkouts = (p: IconProps) => base(<><circle cx="12" cy="12" r="3.2" /><path d="M5 12a7 7 0 0 1 7-7M19 12a7 7 0 0 1-7 7" /></>, p)
export const IconHeart = (p: IconProps) => base(<path d="M12 20s-7.5-4.7-9.8-9.4C.7 7.1 2.3 4 5.5 4c2 0 3.3 1.2 4 2.2C10.2 5.2 11.5 4 13.5 4c3.2 0 4.8 3.1 3.3 6.6C14.5 15.3 12 20 12 20Z" />, p)
export const IconEnergy = (p: IconProps) => base(<path d="M13 2 4 14h6l-1 8 9-12h-6l1-8Z" />, p)
export const IconSleep = (p: IconProps) => base(<path d="M20 14.5A8.5 8.5 0 1 1 9.5 4 7 7 0 0 0 20 14.5Z" />, p)
export const IconRecovery = (p: IconProps) => base(<><path d="M3 12a9 9 0 1 1 3 6.7" /><path d="M3 12v5h5" /></>, p)
export const IconBody = (p: IconProps) => base(<><circle cx="12" cy="5" r="2.5" /><path d="M6 21l2-7-2.5-2.5L7 8h10l1.5 3.5L16 14l2 7M9 14h6" /></>, p)
export const IconNutrition = (p: IconProps) => base(<><path d="M7 3v6a2 2 0 0 0 4 0V3M9 9v12" /><path d="M16 3c-1.7 0-3 2-3 5s1.3 5 3 5v9" /></>, p)
export const IconExplorer = (p: IconProps) => base(<><circle cx="11" cy="11" r="7" /><path d="M21 21l-4.4-4.4" /></>, p)
export const IconSettings = (p: IconProps) => base(<><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.9l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.9-.3 1.7 1.7 0 0 0-1 1.6V21a2 2 0 1 1-4 0v-.2a1.7 1.7 0 0 0-1-1.5 1.7 1.7 0 0 0-1.9.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.9 1.7 1.7 0 0 0-1.6-1H3a2 2 0 1 1 0-4h.2a1.7 1.7 0 0 0 1.5-1 1.7 1.7 0 0 0-.3-1.9l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.9.3h.1a1.7 1.7 0 0 0 1-1.6V3a2 2 0 1 1 4 0v.2a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.9-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.9v.1a1.7 1.7 0 0 0 1.6 1H21a2 2 0 1 1 0 4h-.2a1.7 1.7 0 0 0-1.6 1Z" /></>, p)

export const IconIntro = (p: IconProps) => base(<><path d="M12 3 2 9l10 6 10-6-10-6Z" /><path d="M2 15l10 6 10-6M2 9v6M22 9v6" /></>, p)
export const IconBrand = (p: IconProps) => base(<><path d="M12 2l3 7h7l-5.6 4.3L18 21l-6-4.2L6 21l1.6-7.7L2 9h7Z" /></>, p)
export const IconColors = (p: IconProps) => base(<><circle cx="12" cy="7" r="3" /><circle cx="6" cy="16" r="3" /><circle cx="18" cy="16" r="3" /></>, p)
export const IconType = (p: IconProps) => base(<><path d="M5 5h14M12 5v14" /></>, p)
export const IconSpacing = (p: IconProps) => base(<><rect x="3" y="3" width="18" height="18" rx="2" /><path d="M3 9h18M3 15h18M9 3v18M15 3v18" opacity="0.5" /></>, p)
export const IconSurfaces = (p: IconProps) => base(<><rect x="4" y="4" width="16" height="10" rx="2" /><rect x="7" y="16" width="10" height="4" rx="1.5" /></>, p)
export const IconIcon = (p: IconProps) => base(<><circle cx="12" cy="12" r="9" /><path d="M9 10h.01M15 10h.01M8 14.5c1.2 1.2 2.5 1.8 4 1.8s2.8-.6 4-1.8" /></>, p)
export const IconComponents = (p: IconProps) => base(<><rect x="3" y="3" width="8" height="8" rx="2" /><circle cx="17" cy="7" r="4" /><rect x="3" y="14" width="18" height="7" rx="2" /></>, p)
export const IconWidgets = (p: IconProps) => base(<><rect x="3" y="3" width="7" height="7" rx="1.5" /><rect x="14" y="3" width="7" height="18" rx="1.5" /><rect x="3" y="14" width="7" height="7" rx="1.5" /></>, p)
export const IconCharts = (p: IconProps) => base(<path d="M4 20V10M10 20V4M16 20v-7M22 20H2" />, p)
export const IconLayouts = (p: IconProps) => base(<><rect x="3" y="3" width="18" height="18" rx="2" /><path d="M9 3v18" /></>, p)
export const IconInteraction = (p: IconProps) => base(<><path d="M9 11a3 3 0 1 1 6 0c0 2-3 2.5-3 5" /><path d="M12 19h.01" /></>, p)
export const IconAccessibility = (p: IconProps) => base(<><circle cx="12" cy="4.5" r="1.7" /><path d="M4 9h16M12 9v12M8 21l4-6 4 6M8 14l4 1 4-1" /></>, p)
export const IconTokens = (p: IconProps) => base(<><path d="M12 2l8 4.5v9L12 20l-8-4.5v-9L12 2Z" /><path d="M12 8v8M8.5 6l7 4M8.5 18l7-4" /></>, p)

export const IconSearch = (p: IconProps) => base(<><circle cx="11" cy="11" r="7" /><path d="M21 21l-4.4-4.4" /></>, p)
export const IconChevronDown = (p: IconProps) => base(<path d="M6 9l6 6 6-6" />, p)
export const IconCopy = (p: IconProps) => base(<><rect x="9" y="9" width="12" height="12" rx="2" /><path d="M5 15V5a2 2 0 0 1 2-2h10" /></>, p)
export const IconCheck = (p: IconProps) => base(<path d="M5 13l4 4L19 7" />, p)
export const IconSun = (p: IconProps) => base(<><circle cx="12" cy="12" r="4.5" /><path d="M12 2v2M12 20v2M4.2 4.2l1.4 1.4M18.4 18.4l1.4 1.4M2 12h2M20 12h2M4.2 19.8l1.4-1.4M18.4 5.6l1.4-1.4" /></>, p)
export const IconMoon = (p: IconProps) => base(<path d="M20 14.5A8.5 8.5 0 1 1 9.5 4 7 7 0 0 0 20 14.5Z" />, p)
export const IconMenu = (p: IconProps) => base(<path d="M3 6h18M3 12h18M3 18h18" />, p)
export const IconClose = (p: IconProps) => base(<path d="M6 6l12 12M18 6L6 18" />, p)
export const IconInfo = (p: IconProps) => base(<><circle cx="12" cy="12" r="9" /><path d="M12 11v5M12 8h.01" /></>, p)
export const IconWarning = (p: IconProps) => base(<><path d="M12 3 2 20h20L12 3Z" /><path d="M12 10v4M12 17h.01" /></>, p)
export const IconAlertCircle = (p: IconProps) => base(<><circle cx="12" cy="12" r="9" /><path d="M12 8v5M12 16h.01" /></>, p)
export const IconDownload = (p: IconProps) => base(<><path d="M12 3v12M7 11l5 5 5-5" /><path d="M5 21h14" /></>, p)
export const IconEmptyBox = (p: IconProps) => base(<><path d="M3 9l9-5 9 5-9 5-9-5Z" /><path d="M3 9v8l9 5 9-5V9M12 14v8" /></>, p)
export const IconRun = (p: IconProps) => base(<><circle cx="15.5" cy="5" r="1.8" /><path d="M13 8l-3 3 2 2-1 5M10 11l-4 1 1 3M11 13l4 1 3-2" /></>, p)
export const IconBike = (p: IconProps) => base(<><circle cx="6" cy="17" r="3.2" /><circle cx="18" cy="17" r="3.2" /><path d="M6 17l4-8h4l3 5M10 9l3 4h5" /></>, p)
export const IconWalk = (p: IconProps) => base(<><circle cx="14" cy="5" r="1.8" /><path d="M12 8l-2 4 3 2-1 6M9 12l-3 2 1 4M12 12l3 1 2-3" /></>, p)
export const IconStrength = (p: IconProps) => base(<><path d="M4 9v6M20 9v6M2 10v4M22 10v4M7 12h10" strokeWidth={2} /></>, p)
export const IconSwim = (p: IconProps) => base(<><circle cx="18" cy="6" r="1.8" /><path d="M2 18c1.5 1.3 3 1.3 4.5 0s3-1.3 4.5 0 3 1.3 4.5 0 3-1.3 4.5 0M9 14l5-4 3 3" /></>, p)
export const IconGeneric = (p: IconProps) => base(<><circle cx="12" cy="12" r="9" /><path d="M12 7v5l4 2" /></>, p)
export const IconClock = (p: IconProps) => base(<><circle cx="12" cy="12" r="9" /><path d="M12 7v5l3.5 2" /></>, p)
export const IconDistance = (p: IconProps) => base(<><circle cx="5" cy="19" r="1.6" /><circle cx="19" cy="5" r="1.6" /><path d="M6.5 17.5 17.5 6.5" strokeDasharray="2 2" /></>, p)
export const IconPace = (p: IconProps) => base(<path d="M4 17l6-10 4 6 2-3 4 7M4 17h16" />, p)
