# UI Improvements — Professional Modern UI

Branch: `ui/professional-modern-ui`
Date: 2026-11-30

## What this change does

Applies the Professional Modern UI skill to Qalamix, keeping the
amber brand and all existing behaviour. No new packages, no logic
changes, and the 546 KB `studio_screen.dart` editor is untouched.

## New file

- `lib/ui/design_system.dart` — one place for the visual tokens:
  light and dark colours, an 8 point spacing scale, radius values,
  a type scale with a 12 point floor, and reusable
  `QalamPrimaryButton`, `QalamSecondaryButton` and
  `QalamSectionHeader` widgets. Muted text is a solid colour, never
  a low opacity, so contrast stays above 4.5 to 1.

## Theme (`lib/main.dart`)

- Light scaffold changed from warm cream `#FFFBEB` to calm neutral
  `#FAFAF9`, so muted text reads better.
- Added a full `TextTheme`: display 28, headline 22, title 18,
  body 16, small 14, caption 12. No text in the theme goes below 12.
- Added button, chip, dialog, bottom sheet and divider themes.
  Primary buttons are now 48 points tall with a 16 point label
  and a 12 point radius in both themes.
- Navigation bar: 88 to 76 points tall, labels 10 to 12 points,
  icons 19 to 22 points, and a visible amber indicator for the
  selected destination instead of colour alone.
- Cards: radius 20 to 16. Focused input border: 1.5 to 2 points,
  with comfortable content padding. SnackBar text: 13 to 14.
- True-black dark variant follows the same radius and tokens.

## Home (`lib/ui/home_screen.dart`)

- Logo "Q": white on amber had poor contrast, now ink `#1C1917`
  on amber, logo 34 to 44 points.
- Greeting: solid muted colour instead of 65 percent opacity.
- Headline: 21 to 22 points. Search bar: 42 to 48 points tall,
  icon 16 to 20, text 12.5 to 14.
- Section headers: title 13.5 to 16, "See all" 11 to 12 with a
  larger touch area, using the theme-aware accent colour.
- Hero tile: deeper amber to orange gradient so white text reads
  better, badge and subtitle raised to the 12 point floor.

## Readability floor (`home_polish.dart`, `onboarding_screen.dart`)

- Every text size below 12 points was raised to 12, 12.5 to 14,
  and 13.5 to 14. No layout or copy was changed.

## What was not changed

- No feature, flow, string, asset or dependency was changed.
- `studio_screen.dart`, the engine, models, storage and paper
  code are untouched.
- Dark mode and the true-black option keep working as before.

## How to verify

1. Run `flutter analyze` in `qalam_studio_flutter`.
2. Run the app and check Home, Templates, Onboarding and
   Settings in light mode, dark mode and true-black mode.
3. Check the primary action is visible without scrolling, every
   button is at least 48 points tall, and focus is visible when
   navigating with a keyboard.
4. Check the layout at 360, 768 and 1280 points wide.

Note: `flutter` / `dart` were not available in the environment
where this change was prepared, so `flutter analyze` was not run
here. The change was checked by review and by balanced
brace and parenthesis checks on every edited file.
