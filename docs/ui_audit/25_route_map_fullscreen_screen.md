# UI/UX Audit — Full-screen route map

Date: 2026-12-09 (ui-ux-pro-max checklist; code walk-through, no device run)
Files: `lib/screens/route_map_fullscreen_screen.dart`
Opened from: the inline maps on the run summary and Activity detail (tap).

## Every control checked
| Element | Action | Status |
|---|---|---|
| Close (x) | leave | Works; 44 px |
| Pinch / drag / double-tap | zoom and pan (no rotation) | Works |
| + / − | zoom one level | Works; 44 px; never look disabled at the limits |
| Show whole route | refit | Works; 44 px |
| Start / finish markers, credit | drawn on the map | Works; not announced |

## P1 — Bugs
1. **The map is invisible to screen readers** — no description at all; start / finish markers and the route aren't announced, and the page reads as three unlabeled-feeling buttons.

## P2 — UX gaps
2. **Buttons are 44 px** (Android guidance is 48).
3. **Offline or blocked tiles show nothing** — a plain dark background with the line, and no word on why (the failure only goes to crash reports).
4. **Zoom buttons don't dim at the min / max zoom**, so a tap just does nothing.
5. **Pinch and drag are the only ways to pan**; zoom has buttons, panning has none (fine for most, noted for the accessibility checklist).

Text size: no text on this screen.

## Fix status
All 5 handled 2026-12-09 (5, panning by buttons, left as is). Not committed, not device-checked.
1. The map has one spoken description ("Map of your route. The start and finish are marked. Use the zoom buttons…").
2. Buttons are 48 px.
3. After 3 failed tiles a notice says "Map tiles couldn't load. Your route is still shown."
4. + / − dim at the zoom limits.
