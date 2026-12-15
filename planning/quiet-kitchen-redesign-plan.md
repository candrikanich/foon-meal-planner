# Quiet Kitchen redesign: plan

Source: Figma file `j2U7Hc1NyX3rO3cyctOSRO`, Screens page, frames "This Week · Quiet Kitchen" (15:617),
"Meal detail · Quiet Kitchen" (26:654), "Lists · Quiet Kitchen" (29:689), "Library · Quiet Kitchen" (33:742),
"Library · Filters open" (35:778). Branch `feat/quiet-kitchen-redesign` off `main`.

Repo rule is one issue per PR, so each phase below is meant to become its own issue + PR. This branch carries
Phase 1; later phases branch from `main` after it merges (no stacking, see lessons.md).

## What the Figma pass did not address

1. **Things the screens dropped.** The mocks show the happy path only. Current code also has:
   - This Week: recap/news/check-in/poll prompts, busy-calendar row, past nights ("Earlier this week"),
     claim ("I'll cook"), lock/shuffle, "What can we make?" rescue, Approve, Build my week (empty week).
   - Meal detail: hero photo, verdicts, comments, serving notes, goes-with, prep ahead, steps, recipe link,
     Edit/Archive/Plan it.
   - Lists: store-run section, receipt scan/forwarding, autocomplete suggestions, Out vs Low.
   - Library: search catalog matches, Archived filter, Add menu (quick add / link / browse ideas), photos.
   Decision per item: keep (where), move behind More, or drop. Default: keep everything, compact it.
2. **System chrome vs custom header.** Mocks put a prominent button inline with the large title and a
   subtitle under it. Plan: keep the system large title (collapse on scroll, back nav, iPad/Mac) with the
   button in the toolbar and the subtitle via `navigationSubtitle`; don't hand-roll a header.
3. **Tab bar.** Mock is a floating pill bar; iOS 26's system TabView already renders that. Keep system.
4. **Meal detail is new, not a restyle.** There's no night-aware meal screen today: NightDetailView is a
   sheet Form, MealDetailView is library-only. The mock merges them. Needs a design decision on routing
   (push from the card, replacing the sheet) and on where night controls (effort, who's home, lock) live.
5. **Data the mocks assume but the app doesn't have:**
   - Lists meal source ("For Sheet-pan chicken fajitas"): `WeeklyList.Line.forMeals` isn't persisted on
     `CachedListItem` — needs a cache/model change.
   - Library "Filters · N": filtering is single-select today; multi-select is a behaviour change.
   - Library "Nora's favorite" per row: derivable from `reactions.favorites`, not exposed on the entry;
     what shows when 0 or 3 people favorite it is undefined.
   - "Cook 3:00–6:00 PM" range: only a start-cooking sentence exists.
6. **Design bugs to fix in code, not copy:** filter chips text not centred and uneven widths, no sheet grabber;
   ambiguous bare "Favorites" next to "Filters · 1"; Meal detail has 3 ways to add ingredients; low-contrast
   gray effort pills; "Water" addable to a shopping list.
7. **Accessibility the mocks don't show:** Dynamic Type at accessibility sizes (compact two-column night rows
   must stack), VoiceOver for the effort menu and underline tabs, dark mode for every new surface.

## Phases

1. **Design system components (this branch).** `DesignSystem/Components.swift`: card container,
   pill button styles (prominent / tinted), effort menu pill, underline tabs, section header, list-row action.
   Previews in light, dark and AX sizes. No screen changes. Gate: iOS + macOS build, tests, strings check.
2. **Lists restyle** (smallest; data gaps deferred): Shop prominent, subtitle count, Add button, badges,
   staples row. Meal source note waits for its own data issue.
3. **Library restyle**: row layout instead of grid, count, Filters sheet. Multi-select + favorite-member are
   separate issues.
4. **This Week restyle**: hero tonight card + compact rows, effort menu, underline week tabs, labelled
   View meal / Swap / More. Keep claim, lock, rescue, prompts.
5. **Night meal detail**: new pushed screen merging NightDetail + MealDetail; retire the sheet.

## Decisions (Chris, 2026-11-14)

1. Headings move to SF Pro (done in #331).
2. Library becomes rows without photos (#333). Whether photos come back, or go entirely: #336.
3. Meal detail is paused. The Tonight sheet (family dinner) and meal detail (recipe) both have value;
   how they work together is #335. Phase 5 waits on it. Settled 2026-12-14 (Round 4 → Decisions): they stay
   separate, and the Tonight sheet gains Start cooking. Phase 5's merged screen is dropped.
4. Issues filed for every phase and gap.

## Issues

| # | What |
|---|---|
| #331 | Phase 1: components + SF Pro (this branch) |
| #332 | Phase 2: Lists restyle |
| #333 | Phase 3: Library rows restyle |
| #334 | Phase 4: This Week restyle |
| #335 | Decide: Tonight sheet vs recipe detail |
| #336 | Decide: meal photos |
| #337 | Data: list items remember their meals |
| #338 | Data: Library multi-select filters |
| #339 | Data: Library rows show who favorites the dish |
| #340 | Data: prep line with cook window |

## Round 4: Figma handoff (2026-12-14)

The Figma handoff added frames 01a–10d on the Screens page. Light mode covers all of them. Dark and AX2 exist only for 01 Tonight, 02 onboarding, 03 Store mode and 04 This Week sheets. The audit against `main` is in [quiet-kitchen-audit.md](quiet-kitchen-audit.md). The frames are visual references, and the app's current behavior wins. Every existing control stays, either visible or under More. Allergy flags are never behind a tap.

### Decisions (Chris, 2026-12-14)

1. **Tonight = option A (linked sheet) + Start cooking. Closes #335.**
   - The Tonight sheet and meal detail stay separate screens. The sheet's dish row opens meal detail.
   - For tonight's dish, the sheet also gets a Start cooking button. It shows only when the night has a dish still in the library and that dish has steps.
   - The hero card's Recipe stays, so cooking is two taps from This Week either way.
   - Option B (merged ingredients and steps in the sheet) was turned down:
     - It saves no taps.
     - It would duplicate meal detail: Add to list, allergy chips, serving notes, sides, prep, AI banner and source link.
     - At AX2 the ingredients sit several screens down.
2. **No Cancel on sheets that save on tap.** The frames draw Cancel/Save on screens that apply every change immediately: Tonight, Kitchen, Food rules, Dinner jobs, Away dates, Rating round-up and Couldn't find it. Those screens get Done only. Real editors keep Cancel/Save: the member editor, allergies, the dish editor, I want… and Review receipt.

### Found on main while auditing (fix regardless of the restyle)

- **Cook mode shows no allergy flags** (`CookModeView` shows serving notes only). A cook who goes straight to Start cooking never sees "Contains milk (Nora)". This needs its own fix issue, ahead of Phase 2.
- **The Tonight sheet shows no allergy flags.** They appear only on the hero card and in meal detail. Phase 2 fixes this.

### Phases

Each phase is its own issue and PR off `main`, with no stacking.

1. **Foundations check.**
   - Compare the Figma Foundations page (Colors Light/Dark, Type) with the asset catalog, `Palette`, `Font.foon*`, `Spacing` and `Radius` from #345.
   - Fix only what differs, and add any new component the round 4 frames need, such as the grouped value row (label, value, accessory).
   - Update docs/design-system.md.
   - **Gate:** the design gallery in light, dark and AX2, plus iOS and macOS builds.
   - **Result (2026-12-14): no code change needed.**
     - All seven `Palette` colors in the asset catalog match the Figma variables exactly, in light and dark. Paprika, OnPaprika, Cream, CardSurface, Herb, Caution and Ink were each compared by hex.
     - The tints are the palette color at 14%, as in code.
     - **The Figma Type section is out of date.** It still lists SF Pro Rounded for Large Title, Title and Headline. Code dropped Rounded in #345, and the round 4 frames use plain SF Pro only (Regular, Semibold, Bold). So code is right, and the Foundations page needs updating in Figma.
     - Sizes and weights match `Font.foon*` at the default size.
     - The Figma "secondary" tint is labeled `opacity(0.14)` but its value is 8%. This is a mismatch inside Figma, and no code uses it.
     - Foundations has no spacing or radius tokens, so `Spacing` and `Radius` stay as they are.
     - **No grouped value row component.** SwiftUI's `LabeledContent` already does this in 20+ places (Family, member detail, Night detail and more). A wrapper would be a one-use abstraction, so a phase adds one only if a frame needs something `LabeledContent` can't do.
2. **Tonight (01a, 01d) and meal detail (01c, 05e).**
   - **Pure `TonightActions` function, tested first.** It takes the night, role, today, logged state, poll and dish state, and returns which actions show and which go under More.
   - **Sheet layout:**
     - Hero with allergy flags for whoever's home
     - Swap + More
     - Who's home
     - Dinner plan: an effort menu pill like the hero's, the claim and the lock
     - Meal detail row
     - Start cooking
   - **More holds:** What can we make?, Vote on dinner, Double it/Undo, Dinner jobs and Recent changes + Undo.
   - The calendar busy suggestion stays inline when it applies.
   - **Meal detail** keeps every section and gets a More menu for its toolbar actions. Delete still appears only for a dish that's never been used.
   - **Previews:** planner, member, quick pick, empty night, a dish gone from the library, logged night, open poll, each claim state, dark and AX2.
3. **Sheets with dark/AX2 frames (03, 04).** Restyle only, keeping current behavior:
   - Swap still commits on tap.
   - Couldn't find it stays one tap.
   - Store mode keeps Close and Finish trip.
   - Allergy chips and notes stay on every row.
4. **Onboarding (02).**
   - Keep the two real steps, Create household and then Who's at your table.
   - Keep sample family, invite join, sign out, delete account and the policy links.
   - Keep the allergy consent step.
   - Frame 02c is not the Terms gate. Build it only if the family charter is approved.
   - **Decided (Chris, 2026-12-15):** keep "household" and "Family" in the UI; cut 02c.
   - **Result (#401):** restyle and copy only. Create household gets the intro "A little setup. A shared dinner plan." and "First names and emoji are all you need." Who's at your table gets an Edit on each person, opening the existing person editor. What Foon does for you gets "Less deciding. More dinner." and "You stay in charge. Swap or lock any night." Sample family, invite join, Sign out, Delete my account, policy links, the Terms gate and the allergy consent step are unchanged. Not built: the frame's merged create-and-people screen, the emoji picker, allergies on the people rows (allergies are asked one step later, with consent), and 02b's new "Try planning" and "Try the shopping list" demos (Phase 6 candidates).
5. **Light-only groups (05a–d, 06–10).**
   - Derive dark and AX2 from the tokens.
   - One PR per group.
   - All four reactions stay one tap.
6. **New features from the frames.** Only the ones Chris picks, one issue each, each with a docs/spec.md update.

### Open questions

1. ~~Say "kitchen" in the UI, or keep household and Family?~~ Keep household and Family (2026-12-15).
2. ~~Frame 02c, the family charter ("At our table"): build it with nothing stored, or cut it?~~ Cut (2026-12-15). It never replaces the Terms gate or the allergy consent.
3. Which new features from the frames, if any? Candidates:
   - Per-night dinner note
   - Move or remove a night's dish
   - Multiple-choice polls with voter names
   - Couldn't find it options
   - Freezer portions and thaw reminders
   - New food-rule types
   - Manual job assignment and rotation pairs
   - Per-person away dates
   - Effort in saved schedules
   - Typed dinner memories (conflicts with the spec's photo-only memories)
   - Week recap carry-over
   - Receipt-apply toggles
   - Household rename
4. The frames are iPhone only. Keep today's iPad and Mac layouts?
5. Are there notes in the Figma spec block "Design Quiet Kitchen screens"? The API couldn't read it.
