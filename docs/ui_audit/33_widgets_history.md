# 33 — Small widgets, screen 6: History

Date: 2026-12-11. Not committed.

Widgets: rename_run_sheet, watch_import_card, route_map_preview, route_trace_painter, history tab rows.

## Found and fixed
- Rename sheet footer (counter + Cancel + Save) overflowed at 2x → counter shrinks, Cancel/Save wrap onto two lines when needed. Test: test/widgets/rename_sheet_large_text_test.dart (320x568, 2x, Save ≥48px).
- Watch/Health import card "Import" button was a bare 40px tap area → 48px `Tappable`, announced as a button.

## Clean at 2x
History tab tests (already include a 2x case), route map preview.
