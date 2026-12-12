---
name: macos-hud-visual-design
description: Specialized skill for designing native macOS menu bar HUD popovers with clear surface hierarchy, thermal color semantics, and crisp typography.
---

# macOS HUD Visual Design Skill

## Core Principles

1. **Thermal Color Semantics**: Map temperatures to intuitive semantic colors so cool readings under 55C appear in calm cyan or blue, moderate readings between 55C and 75C appear in warm amber, and high readings above 75C appear in vibrant coral.
2. **Layered Surface Hierarchy**: Group related controls into subtle rounded cards with soft border strokes and balanced internal padding so each functional zone reads as a distinct unit.
3. **Progressive Disclosure Hierarchy**: Present primary mode choices as a binary toggle (`Auto` versus `Custom`) and reveal secondary controls (`Temp Graph` versus `Fixed Speed`) only when `Custom` is active. Keep every tab bar, segmented picker, and preset group to at most 3 options.
4. **Typography and Alignment**: Pair bold rounded monospaced digits for live telemetry values with crisp secondary labels and keep every horizontal control row free of text truncation.
5. **Clean Copy Compliance**: Write affirmative, action focused labels and status descriptions free of semicolons, hyphens, dashes, and emojis.
