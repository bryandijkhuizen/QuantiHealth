# Project Instructions

@AGENTS.md

## Token Efficiency
- Search before reading files.
- Read only files relevant to the task.
- Avoid full repository scans.
- Reuse previously gathered context.
- Limit command output to relevant results.
- Prefer targeted tests over full test suites,
  unless changes affect shared functionality.

## Implementation
- Make the smallest complete change.
- Reuse existing components and patterns.
- Avoid unrelated refactoring.
- Do not introduce unnecessary dependencies.
- Preserve existing functionality.

## Communication
- Skip unnecessary explanations.
- Do not repeat the requested task.
- Do not print entire files after editing.
- Report changes, validation and remaining issues.

## Context Management
- Consult docs/ only when relevant.
- Use subagents only when they add clear value.
- Preserve decisions, modified files and test
  results during context compaction.
