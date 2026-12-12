---
name: macos-hud-visual-design
description: Specialized skill for designing native macOS menu bar HUD popovers with clear surface hierarchy, thermal color semantics, and crisp typography.
---

# macOS HUD Visual Design Skill

## Core Principles

1. **Neutral Thermal Semantics**: Present live temperatures and RPM values in calm `.primary` typography on neutral translucent surfaces. Reserve a single muted warm indicator dot (`80C` and above) for status dots rather than coloring numbers, borders, or cards.
2. **Unified Muted Slate Accent**: Use a subtle, desaturated slate blue (`Color(red: 0.42, green: 0.56, blue: 0.72)`) and soft monochrome fills (`Color.primary.opacity(...)`) for active controls, gauges, and curve lines so the interface stays neutral regardless of the user's system accent color.
3. **Soft Surface Hierarchy**: Group related controls into subtle continuous rounded cards (`Color.primary.opacity(0.045)`) with `0.5pt` hairline strokes (`Color.primary.opacity(0.09)`) and balanced internal padding.
4. **Progressive Disclosure Hierarchy**: Present primary mode choices as a binary toggle (`Auto` versus `Custom`) and reveal secondary controls (`Temp Graph` versus `Fixed Speed`) only when `Custom` is active. Keep every tab bar, segmented picker, and preset group to at most 3 options.
5. **Typography and Alignment**: Pair semibold rounded monospaced digits for live telemetry values with crisp `.secondary` and `.tertiary` labels and keep every horizontal control row free of text truncation.
6. **Clean Copy Compliance**: Write affirmative, action focused labels and status descriptions free of semicolons, hyphens, dashes, and emojis.
