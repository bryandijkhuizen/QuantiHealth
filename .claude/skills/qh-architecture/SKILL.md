---
name: qh-architecture
description: Plan a cross-cutting or large QuantiHealth change (new app surface, new data flow, the Quantivita Desktop vision) before writing code. Use when a task spans more than one app/service or has no obvious existing pattern to follow.
---

# QuantiHealth architecture planning

Use this before implementing anything that:
- Introduces a new app, service, or deployment target.
- Changes how `QuantivitaNative`, `ProgressaNative`, or `services/quantivita-mcp/server` exchange data.
- Implements a chunk of `docs/quantivita-desktop-vision.md`.

Steps:

1. Inspect what already exists before proposing anything new — current services, data models, sync paths (`graphify query` first; see `AGENTS.md`).
2. Identify what the existing `services/quantivita-mcp/server` (Express + `@modelcontextprotocol/sdk`) already exposes, including its current `public/` static dashboard, before deciding whether to extend it or add a new frontend target.
3. Write the proposal down (constraints, risks, phased plan) before coding — don't start Phase N+1 work until Phase N is reviewed.
4. Flag open product/stack decisions (framework choice, hosting, auth model) back to the user instead of guessing — these are expensive to reverse.
5. Preserve all existing functionality; prefer additive changes over refactors.

For the Quantivita Desktop vision specifically, follow its own "Instructions for Claude" (section 22 of `docs/quantivita-desktop-vision.md`) — inspect first, propose, then implement in phases, never all at once.
