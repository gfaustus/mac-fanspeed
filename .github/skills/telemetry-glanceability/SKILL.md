---
name: telemetry-glanceability
description: Specialized skill for at a glance hardware telemetry cards, proportional RPM and temperature gauges, and comparison between actual and target fan speeds.
---

# Telemetry Glanceability Skill

## Core Principles

1. **Live RPM Tachometer Bar**: Display a continuous visual progress bar comparing actual fan RPM and target fan RPM across the hardware minimum to maximum range so users can immediately see whether the fan is spinning up, holding steady, or spinning down.
2. **Proportional Sensor Cards**: Enhance temperature sensor cards with mini thermal progress bars and active sensor highlights so the user can compare CPU Peak, CPU Average, GPU Peak, and System Warmest readings at a glance.
3. **Clear Status Badging**: Show an explicit mode and helper status badge in the header so the user always knows whether macOS automatic control, fixed manual target, or smoothed temperature curve control is active.
4. **Zero Truncation Guarantee**: Validate all three mode views with rendered PNG snapshots and automated pixel bounds checks to ensure every label and readout fits cleanly.
