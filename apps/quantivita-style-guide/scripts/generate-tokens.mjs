#!/usr/bin/env node
// Generates tokens.css and tokens.swift from the single canonical source,
// src/tokens/tokens.json. Do not hand-edit the generated files.
import { readFileSync, writeFileSync, mkdirSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = dirname(dirname(fileURLToPath(import.meta.url)))
const tokens = JSON.parse(readFileSync(join(root, 'src/tokens/tokens.json'), 'utf8'))

const kebab = (s) => s.replace(/([a-z0-9])([A-Z])/g, '$1-$2').toLowerCase()

function colorVars(scheme) {
  return Object.entries(tokens.color[scheme])
    .map(([k, v]) => `  --qv-${kebab(k)}: ${v};`)
    .join('\n')
}

function domainVars() {
  return Object.entries(tokens.domain)
    .map(([k, v]) => `  --qv-domain-${kebab(k)}: ${v.toLowerCase()};`)
    .join('\n')
}

function scalarVars(group, unit = '') {
  return Object.entries(tokens[group])
    .map(([k, v]) => `  --qv-${group}-${kebab(k)}: ${v}${unit};`)
    .join('\n')
}

function shadowVars(scheme) {
  return Object.entries(tokens.shadow[scheme])
    .map(([k, v]) => `  --qv-shadow-${kebab(k)}: ${v};`)
    .join('\n')
}

function fontVars() {
  const lines = [
    `  --qv-font-family: ${tokens.font.family};`,
    `  --qv-font-mono: ${tokens.font.mono};`,
  ]
  for (const [k, v] of Object.entries(tokens.font.size)) lines.push(`  --qv-font-size-${kebab(k)}: ${v}px;`)
  for (const [k, v] of Object.entries(tokens.font.weight)) lines.push(`  --qv-font-weight-${kebab(k)}: ${v};`)
  for (const [k, v] of Object.entries(tokens.font.lineHeight)) lines.push(`  --qv-line-height-${kebab(k)}: ${v};`)
  for (const [k, v] of Object.entries(tokens.font.letterSpacing)) lines.push(`  --qv-letter-spacing-${kebab(k)}: ${v};`)
  return lines.join('\n')
}

function motionVars() {
  const lines = []
  for (const [k, v] of Object.entries(tokens.motion.duration)) lines.push(`  --qv-duration-${kebab(k)}: ${v};`)
  for (const [k, v] of Object.entries(tokens.motion.easing)) lines.push(`  --qv-easing-${kebab(k)}: ${v};`)
  return lines.join('\n')
}

const css = `/* GENERATED FILE — edit src/tokens/tokens.json and run \`npm run tokens\` instead. */
:root {
${colorVars('light')}
${domainVars()}
${scalarVars('radius', 'px')}
${scalarVars('spacing', 'px')}
${scalarVars('breakpoint', 'px')}
${fontVars()}
${shadowVars('light')}
${motionVars()}
  color-scheme: light;
}

:root[data-theme='dark'] {
${colorVars('dark')}
${shadowVars('dark')}
  color-scheme: dark;
}

@media (prefers-color-scheme: dark) {
  :root:not([data-theme='light']) {
${colorVars('dark')}
${shadowVars('dark')}
    color-scheme: dark;
  }
}

@media (prefers-reduced-motion: reduce) {
  :root {
    --qv-duration-fast: 0ms;
    --qv-duration-base: 0ms;
    --qv-duration-slow: 0ms;
  }
}
`

function swiftColor(hex) {
  const h = hex.replace('#', '')
  const r = (parseInt(h.slice(0, 2), 16) / 255).toFixed(4)
  const g = (parseInt(h.slice(2, 4), 16) / 255).toFixed(4)
  const b = (parseInt(h.slice(4, 6), 16) / 255).toFixed(4)
  return `Color(red: ${r}, green: ${g}, blue: ${b})`
}

function swiftStaticColor(name, light, dark) {
  return `    static let ${name} = Color(light: ${swiftColor(light)}, dark: ${swiftColor(dark)})`
}

const colorKeys = Object.keys(tokens.color.light)
const swift = `// GENERATED FILE — edit src/tokens/tokens.json and run \`npm run tokens\` instead.
// Quantivita design tokens, SwiftUI mapping.
import SwiftUI

extension Color {
    /// Convenience initializer resolving to a different color per light/dark appearance,
    /// matching the semantics of the web tokens' :root / [data-theme='dark'] pair.
    init(light: Color, dark: Color) {
        self = Color(UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light)
        })
    }
}

enum QVColor {
${colorKeys.map((k) => swiftStaticColor(k, tokens.color.light[k], tokens.color.dark[k])).join('\n')}
}

enum QVDomainColor {
${Object.entries(tokens.domain)
  .map(([k, v]) => `    static let ${k} = ${swiftColor(v)}`)
  .join('\n')}
}

enum QVRadius {
${Object.entries(tokens.radius)
  .map(([k, v]) => `    static let ${k}: CGFloat = ${v}`)
  .join('\n')}
}

enum QVSpacing {
${Object.entries(tokens.spacing)
  .map(([k, v]) => `    static let s${k}: CGFloat = ${v}`)
  .join('\n')}
}
`

mkdirSync(join(root, 'src/tokens'), { recursive: true })
mkdirSync(join(root, 'public/tokens'), { recursive: true })

writeFileSync(join(root, 'src/tokens/tokens.css'), css)
writeFileSync(join(root, 'public/tokens/tokens.css'), css)
writeFileSync(join(root, 'public/tokens/tokens.json'), JSON.stringify(tokens, null, 2) + '\n')
writeFileSync(join(root, 'public/tokens/tokens.swift'), swift)

console.log('Generated tokens.css and tokens.swift from tokens.json')
