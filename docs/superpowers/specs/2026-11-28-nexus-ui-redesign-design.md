# Nexus UI redesign

Date: 2026-11-28
Status: approved and implemented
Scope: Flutter UI only (`lib/theme.dart`, `lib/widgets/`, `lib/screens/`). No behaviour changes.

## Why

The first version worked but looked like a default template: heaviest-weight headings everywhere, tracked uppercase labels, every block a bordered rounded card, tinted pill badges, three equal role cards with icon circles, and the stock Roboto font. The redesign applies the rules from the anti-AI-slop UI skills the team reviewed ([heydamir/unslop](https://github.com/heydamir/unslop), [nate-zz/DeSlop](https://github.com/nate-zz/DeSlop), [anti-ai-slop](https://github.com/Vinayak-Shukla-03/anti-ai-slop), [no-ai-design-slop](https://tessl.io/registry/skills/github/MengTo/Skills/no-ai-design-slop)). These were read as a checklist; none were installed.

## Direction

- **Product:** emergency coordination for citizens, ambulance crews and hospitals.
- **Character:** calm, urgent, legible. A control room at night, not "clean and modern".
- **World:** the navy from the pitch deck as a dark theme, plus a light theme for outdoor sunlight. The app follows the phone setting.
- **Colour:** chrome is neutral. Colour appears only where it means something:
  - red = patient, teal = ambulance, blue = hospital (the same on the map, in figures and in icons)
  - severity: critical red, serious amber, stable green
  - one accent, emergency red, used only for the primary action
- **Signature:** a heartbeat trace. It is the product mark and the status progress line (`StatusTrace`). It appears nowhere else.

## Tokens (`lib/theme.dart`)

| Token | Value |
|-------|-------|
| Spacing | 4px grid: `Sp.a` 4, `b` 8, `c` 12, `d` 16, `e` 24, `f` 32 |
| Radius | `Rad.control` 8, `Rad.card` 12 |
| Sans | IBM Plex Sans 400, 500, 600 |
| Mono | IBM Plex Mono 400, 500, for large figures, scores and vitals only |
| Type scale | 12, 13, 14, 15, 16, 17, 20, 26 (mono figures 28 to 44) |
| Colours | `NxColors.dark` and `NxColors.light`, read with `context.nx` |
| Elevation | none: flat surfaces with a hairline border, no shadows or glows |

Fonts are bundled in `assets/fonts/` (SIL Open Font License 1.1, see `OFL-IBMPlexSans.txt`), so they work offline.

## Rules to keep following

1. Take colours, spacing and radii from the tokens. No hex values or one-off numbers in screens.
2. Weights 400 to 600. Sentence case. No tracked uppercase labels, no italics for emphasis.
3. One icon set (Material, outlined), 16 to 24px. No emoji.
4. Meaning-carrying colour only (see above). No gradients, glows, or coloured shadows.
5. Do not put everything in a card. Use `Surface` for a real group (a brief, a hospital) and hairline-divided rows for lists.
6. No pill badges. Severity and live states are a small dot plus a label (`DotLabel`).
7. Copy: no exclamation marks, no greetings, no trailing periods on labels, no hype words. Buttons name the action.
8. Touch targets at least 44px. Text contrast at least 4.5:1 (check both themes).
9. Motion only to explain state. No looping or decorative animation.

## Screens

- **Role picker:** wordmark, tagline, and the three roles as one divided list (not three equal cards). Role icons use the map role colours.
- **Citizen form:** flat selectable options for emergency type and severity, filled inputs, map with a pin, GPS and demo-spot buttons.
- **Matches:** map above a divided list. Each row has rank, name, area, score, and ETA, distance and beds as quiet metadata. The selected row shows the three score bars. The dispatch bar names the hospital.
- **Tracking (citizen) and crew job:** full-screen map with a draggable bottom sheet (status headline, heartbeat trace, ETAs, hospital, patient brief, log). The crew's only action, "Patient on board", is a real button. Other states are information rows, not disabled buttons.
- **Hospital:** the free-bed count leads, with +/- controls; incoming patients follow with the shared brief and a handover button.

## Review process

Screens were rendered to PNG with the real fonts in both themes and checked by eye (`tool/screenshots_test.dart`). That review found and fixed: truncated status labels, clipped dropdown labels, a disabled button that read as dead, a truncated dispatch label, cluttered map pins, and awkward ETA figures. Map tiles are not drawn in that tool (no network in tests), so the real OpenStreetMap tiles in dark mode still need a look on a device.

## Not done

- No run on a real device or emulator yet (Android licences must be accepted first).
- Dynamic type at large font scales and screen-reader order have not been tested.
