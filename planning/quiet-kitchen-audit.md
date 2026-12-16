# Quiet Kitchen handoff audit (round 4), 2026-12-14

Figma file `j2U7Hc1NyX3rO3cyctOSRO`, Screens page, frames 01a–10d (light mode). The frames are visual references. The app on `main` (608ca0d) is the source of truth for behavior. Plan: [quiet-kitchen-redesign-plan.md](quiet-kitchen-redesign-plan.md) → Round 4.

**Status (2026-12-16):** every gap below is resolved: built, kept as is, or turned down. What happened to each is in the plan's Round 4 → Status. The file:line references are from 608ca0d and are now out of date.

**Tags**

| Tag | Meaning |
|---|---|
| [allergy] | The frame hides, drops or weakens an allergy flag or consent step |
| [missing] | The frame drops an existing control |
| [state] | The frame doesn't draw this state |
| [new] | Behavior or data the app doesn't have |
| [conflict] | The frame contradicts the app or a product rule |
| [done] | The frame already matches the app |

Read-only subagents wrote these reports. I checked the claims below in the code myself:

- **Tonight sheet (`NightDetailView`):** shows no allergy flags. A grep for allergy or flag finds nothing. The flags appear on the hero card and in meal detail.
- **Cook mode (`CookModeView`):** shows serving notes but no allergy flags. A cook who goes straight to cooking sees no warning.
- **Allergy chips present:** Swap and Start a poll rows carry `AllergyChips`, and store-mode rows carry the allergy `lineNote`.
- **Reactions:** the set is favorite, good, not_for_me, tired_of_it (`Core/Dinner/ReactionKind.swift`).
- **"Agreements" means two things.** In the app it's the Terms and Privacy gate (`Features/Agreements`). Frame 02c is a family charter, a different thing.

---

## Tonight, Meal detail, More (01a–01d, 05e)

**Audit of qk-handoff.** The worktree is on 608ca0d, which is origin/main. I read the code and ran no builds.

**Decisions already made.**
- Meal photos are gone. docs/design-system.md:86 records the decision from 2026-11-15, and #346 took them off every screen.
- Meal detail already uses the Quiet Kitchen layout, with a pill-styled "Start cooking" button (MealDetailView.swift:62) and `foonCard` sections.
- The plan's old "meal detail is paused / #335" decision is stale. The hero's "View meal" already opens NightDetailView.

**Tap path from This Week to Cook mode**
1. Tonight's hero "View meal" (DayCardHero.swift:124) sets `openNight` (WeekView.swift:371). That presents the NightDetailView sheet (WeekView.swift:86).
2. Tapping the dish title in that sheet pushes MealDetailView (NightDetailView.swift:314). It only does so if the meal is still in the library.
3. "Start cooking" (MealDetailView.swift:62) opens CookModeView as a fullScreenCover (MealDetailView.swift:120). Macs get a sheet instead.
- "Start cooking" appears only when `meal.steps` is non-empty.
- Shorter route: hero **More**, then **Recipe** (DayCardHero.swift:145), which opens RecipeSheet (WeekView.swift:89). RecipeSheet wraps MealDetailView, so "Start cooking" is the next tap.
- Non-tonight rows have a "Recipe" link (DayCardRow.swift:87) that opens the same RecipeSheet. A tap anywhere on a row opens the night sheet (WeekView.swift:373).

**01a Tonight linked sheet**
- [done] The sheet shows the dish, its sides, a link to the meal, who's home, effort, lock, who's cooking and the dinner note (see [new] below). The link is the title row (NightDetailView.swift:304-318). It has no "Meal detail ›" label, though a chevron is drawn.
- [conflict] Toggling "Who's home" saves on tap (NightDetailView.swift:143). The frame's "Cancel / Done" suggests a draft model. The toolbar has only "Done" (:181), which just dismisses.
- [conflict] The frame has a "Cancel" button, and the app has none here.
- [conflict] Effort is a segmented picker with four values (NightDetailView.swift:120-126). The frame draws a single "Rushed ⌄" menu pill. The hero card already uses `EffortMenu`.
- [new] "Dinner note / Edit" has no night-level note. `WeekNight` (Core/Week/Week.swift:14-33) has no note field, and NightDetailView has no note UI. Serving notes are per meal and member (MealDetailView.swift:261). This needs its own data issue.
- [allergy] The sheet shows no allergy flags. They show on the hero card (DayCardHero.swift:12-14, `groups.warnings`) and in the MealDetailView header chips (:155-157). The frame doesn't draw them either, so the hero warnings must stay and the sheet shouldn't be where they are lost.
- [missing] Frame 01a omits these existing controls, and 01d covers only some of them:
  - Swap (:102)
  - "Dinner at" (:99)
  - Calendar-busy suggestion (:80-90)
  - "What can we make?" and "Vote on dinner" (:42-71)
  - Double it / Undo Double it (:231-288)
  - Recent changes with Undo (`NightChangesSection`, PlanActivityView.swift:57-101)
  - The claim release and "didn't cook" buttons (NightClaimSection.swift:40-63)
  - The member-gated Dinner jobs section (:208)
- [state] The sheet is not drawn for these cases:
  - Member (non-planner): effort is plain text, "Home/Out" is read-only, and lock is hidden (:128-130, :149-155, :159).
  - A night whose meal is gone from the library: the title is plain text (:316).
  - Quick-pick or empty night (:319-322).
  - Night not found (:35).
  - A load error (:172).
  - A long dish name at accessibility sizes.
  - The Mac layout.
- The claim section appears in four states: offer, someone else cooking, on hold, and logged. The frame draws only "Open / I'll cook". Passing the phone for a member with no account (NightClaimSection.swift:64-74) is not drawn.

**01b Merged detail**
- B shows a "Cook" button, with no Done or Swap, and puts ingredients (with "Add") and the method inline in the sheet. A is already decided, so no action.
- B puts "Cook" in the toolbar, but "Start cooking" is a full-width pill in MealDetailView.

**01c Meal detail**
- [new] The "Family tonight" block (Cooking / Dinner jobs) is not part of MealDetailView. That view has no night context, and the jobs and cook line live in NightDetailView (:112-114). Merging the two would be the "Phase 5" work.
- [new] "Rice and black beans · 20 min" implies a cook-time field. I found no time field in the sections I read (`servings` appears at MealDetailView.swift:160). This is unverified, so check `LibraryMeal`.
- [done] Ingredients with "Add" buttons (:340-353), Steps (:393) and "Add all to list" (:310) match.
- [done] "‹ This Week" is the back button.
- [missing] Frame 01c drops these sections, and 05e covers only some of them:
  - "What everyone thinks" verdicts (:172)
  - Comments, with Hide/Show for planners (:199-238)
  - Serving notes (:261)
  - "Goes with" (:357)
  - Prep ahead (:378)
  - The chips for allergy flags, "Trying" and "Archived", and the "Made by" line (:139-160)
  - Serves and history
  - The AI "tidying up" label (:48)
  - Original-recipe link (:76)
- [allergy] The frame drops the allergy chips from the meal header (:155-157, `entry.flags` and `uncheckedNote`). They must stay visible.
- [state] The frame doesn't draw these cases:
  - Member view: no Edit or More, and "Add all" depends on `canAddToList` (:304).
  - A dish with no steps: the Start cooking button is hidden (:61).
  - No ingredients (:317-318).
  - Archived, or the dish deleted while open.

**01d Tonight · More**
- [conflict] Most More items have no home in the app. The app's night menu has only Shuffle or Pick for me, and Lock or Unlock (DayCardParts.swift:117-126). Swap is its own button on the hero.
- [done] Lock night (:123).
- [new or conflict] These appear in the frame, and I found no matching control:
  - "Move to another night": none found. Swap and Double it are the closest.
  - "Remove from this night": unverified. Swap and clearing may exist, so grep `NightUpdate` before filing.
  - "Dinner jobs" editing: the sheet only reads jobs.
  - "Add a note": same data gap as 01a.
  - "Shopping list" per night: unverified.
- [new] "Start a poll" exists as "Vote on dinner", but only for tonight, with at least two voters, and with no open poll (NightDetailView.swift:49-51). It is not general.
- [conflict] "Remove from this night" must archive or clear and never hard-delete. Deleting a dish is possible only for a never-planned dish (`canDelete`, LibraryStore.swift:226).
- [missing] The frame has no "What can we make?" (`rescue`, DayCardHero.swift:155) or planner gating. A member sees "Recipe" only.
- [state] Shuffle is disabled when the night is locked (DayCardParts.swift:121). Locking is planner-only (:113).

**05e Dish · More**
- [done] The app has Edit, Plan it, Copy and tweak, Archive, Back in rotation and Delete as `.secondaryAction` toolbar items (MealDetailView.swift:417-452). All are planner-only (`canEdit`).
- [conflict] "Delete dish" is shown unconditionally in the frame. The app shows it only when `library.canDelete` is true, meaning the dish has never been planned or cooked (the documented exception), and it asks for confirmation (:99-113). The frame must show Delete conditionally.
- [conflict] "Rate the dish: Loved it · Fine · Not for us" uses the wrong vocabulary. The reactions are favorite, good, not_for_me and tired_of_it (Core/Dinner/ReactionKind.swift). "Tired of it" is missing, and "Not for us" risks reading as a rating of the people rather than the dish.
- [conflict] The frame puts rating on meal detail. In the app, rating happens in DinnerCard prompts on This Week (Features/Week/DinnerCard.swift). MealDetailView only displays verdicts, and its `reaction` and `rate` greps found nothing.
- [new] "Add a dinner memory" is not on meal detail. Memories live in Family (DinnerMemoriesView.swift) and DinnerCard.
- [new] "Organize: Favorites / Nora / Edit" is a per-member favorites editor, which the app doesn't have. It is the same gap as #339 (derived from `reactions.favorites`).
- [done] "View original link" matches the pill link at MealDetailView.swift:76. "Add all to shopping list" matches :310. But Add-all is gated by `canAddToList`, meaning a sync service and an editing-capable subscription.
- [missing] Frame 05e omits "Plan it", "Copy and tweak" and "Back in rotation".
- [state] Archived and trial states, and member view.

**Cook mode (CookModeView)**
- [allergy] Cook mode ("Before you start", :71-90) shows serving notes and ingredients, with no allergy flags or warnings. The frames don't cover it, but note that "Cook" in 01b and 01c leads here, so a cook who skips the sheet sees no warning. This is a gap in the app.
- [state] When a dish has no steps, "Start cooking" is hidden (:61), and cook mode itself shows the empty-steps text (:89).
- A detail on 01b: its toolbar "Cook" would be a shortcut that skips the sheet, so the path above would change.

**Unverified**
- Whether the app has a per-meal cook-time field.
- Whether "Remove from this night" or "Move to another night" exist in WeekStore.

---

## Onboarding, Store mode, Lists (02, 03, 08)

Audit of the Quiet Kitchen frames against `qk-handoff`. The worktree is at 608ca0d (merge of PR #381). I read the planning doc and `docs/design-system.md` first. I changed no files and built nothing. Line numbers are in `Foon/Features/...` unless a full path is given.

**Decisions already made on main**
- Meal photos are gone (#346), which is stated in `docs/design-system.md`. None of these frames show photos, so there is no conflict.
- Allergy chips are never behind a tap (design-system.md, Components table).

**02a Create a family**
- [conflict] The app says "Household" in `Onboarding/CreateHouseholdView.swift:139` and "Create household" at :171. The frame says "Family name", "Your kitchen" and "Create a family". Only the Family screen already says "Family"; CLAUDE.md vocabulary says Household.
- [missing] The frame drops these controls:
  - "Load a sample family", with its confirm dialog (:91-110)
  - the invite-code join (:112-133)
  - "Sign out" (:201)
  - "Delete my account" (:183)
  - `PolicyLinks` (:128)
  The invite join and sign out cannot be dropped, so they need a home.
- [state] The app is two steps: `CreateHouseholdView` (name, emoji, "You"), then `FamilyStep` (`OnboardingFlow.swift:113-137`). The frame merges them.
- [state] The frame does not draw these:
  - the Terms gate sheet that blocks create (:190)
  - `store.errorMessage` (:177)
  - the disabled state of Next (`canCreate`, :37)
  - the Apple given-name prefill (:212)
- [conflict] The frame's member rows say "Milk allergy" and have an Edit button. `MemberRow` (`Family/FamilyView.swift:366-405`) shows age, role and status only. In onboarding, allergies are entered later in `AllergyStep` (`OnboardingFlow.swift:139-210`). There, "Agree and save" (:180) is the consent. A "Milk allergy" line on this step implies a person's allergy is recorded without consent.
- [new] The frame has per-row Edit. The onboarding rows are plain and have no edit (`OnboardingFlow.swift:123`); the only entry point is "Add someone" (:126).
- [conflict] The emoji "Choose" control is a picker. The app has a fixed 8-emoji grid (`CreateHouseholdView.swift:7,145`).
- [done] The footer idea "First names and emoji are all you need" matches the minimal-data rule.

**02b What Foon does for you**
- [state] The frame has no Skip. The step is skippable per `OnboardingFlow.swift:4`. I did not verify how `ShowcaseStep` wires Skip.
- [new] The "Try a busy night" demo with a "Rushed · 20 minutes" card is a showcase interaction. `OnboardingShowcase.swift` and `ShowcaseStep.swift` (unverified detail) already build a demo from the household's own dishes. The frame uses "Tortillas" with allergy-style copy, so it should be checked against the AI-unavailable path.
- [done] The card-feed shape already matches (design-system.md Round 2, onboarding showcase).

**02c Agreements**
- [conflict] "Agreements" in the app means Terms of Use and Privacy Policy, via `AgreementsGateView` (`Features/Agreements/AgreementsGateView.swift:6-78`). It has "Before you start" / "We updated our terms", `PolicyLinks`, Agree, and Sign out or Cancel. The frame is a different thing: family table values ("Rate the dish", "Allergies stay visible", "Dinner jobs") with checkmarks. It has no Terms and Privacy links and no Sign out.
- [new] A table-values screen has no model, storage or log in the app.
- [new] Choosing dinner jobs during onboarding does not exist. Jobs live in `Family/DinnerJobsView.swift` and are off until a planner turns them on.
- [allergy] The frame's "Allergies stay visible" is not the allergy consent. Consent is `AllergyConsent.statement`, which only appears on the Yes path of `AllergyStep` (`OnboardingFlow.swift:157`) and is logged by "Agree and save". If this frame replaces that step, consent would be dropped. It must not.
- [conflict] "You can revisit these in Kitchen." "Kitchen" is only a `LabeledContent` row in Family (`FamilyView.swift:115`), not a screen.
- [state] The legal gate does not show for kids (spec says kids never see it). The frame draws no kid or non-parent variant.

**03a Store mode**
- [done] The aisle sections, the checked items sinking, and the keep-awake behavior are in `Lists/StoreModeView.swift:42-86,176`.
- [allergy] Rows do carry the allergy note. `ListEntryRow` renders `entry.lineNote` as a caution-tinted `Label` with a warning triangle (`ListsView.swift:~358-362`). The frame's "Check for milk" is plain text, so the caution styling must stay.
- [conflict] The vocabulary differs. The frame says "Picked up" and "2 of 6 picked up". The app uses "In the cart" (`StoreModeView.swift:79`), and `ListBoard.summary` has `got` and `left` counts.
- [new] The "2 of 6 picked up" progress line has no equivalent. The app shows the count only in the Finish summary alert (:161-173).
- [missing] The frame has "Done" only. The app has "Close" plus "Finish trip" (:94-97). "Finish trip" records the trip through `ListBoard.finishTrip` (:156). A single "Done" would lose that.
- [missing] The frame omits "Just added" chips (`ListEntryRow.chips`, store run), the "For next time" section (:67-77), and the "Everything's in the cart" state (:37).
- [state] Not drawn: the empty state, offline (the cart works offline, second-shopper check-offs arrive over Realtime), and accessibility sizes (`ListEntryRow` stacks at AX sizes).

**03b Couldn't find it**
- [conflict] The frame is a sheet with Cancel and Save ("No changes until you save"). The app acts on tap: a swipe or context-menu action (`StoreModeView.swift:47-61`) calls `couldntFind`, which writes the item to the quick list (`Core/Lists/ListBoard.swift:256-263`). It keeps the amount and allergy note and adds "Couldn't find it last trip".
- [new] "Find a substitute", "Skip for tonight" and "Let the kitchen know" with a note are all new behavior. The note in particular is free text, and the spec says list notes are cleared when allergy alerts go off. The substitute idea also touches food rules, so it needs its own issue.
- [done] "Keep on the list" matches today's only behavior.
- [state] Not drawn: a long item name, and the case where the item is already on the quick list (`couldntFind` returns `[]` when `entry.hasQuickLine`).

**08a Keep on hand**
- [done] The In, Low and Out choices already exist as `StockPicker` (`KeepOnHandView.swift:72`).
- [new] The Pantry and Fridge groups do not exist. The list is a flat, name-sorted list (:22-26). Lists-level grouping uses `ItemCategory`, and I did not find a location field.
- [missing] The frame drops these:
  - the "Add a staple" field, which supports comma-separated names (:33,86)
  - the "Stop keeping" swipe action (:49)
  - pull to refresh (:63)
  - the error and offline messages when adding (:121-123)
- [conflict] The "2 things running low … Add" panel implies a manual add to this week's list. In the app, Out goes straight on the quick list and Low goes on the next weekly list automatically (:55). No manual add exists.

**08b Freezer**
- [conflict] The app screen is titled "Freezer stash" (`FreezerView.swift:90`; Lists row at `ListsView.swift:58`). The frame says "Freezer". The frame also shows "Use" per row; the app has "Used up" and "Toss" swipe actions and a context menu (:27-38), and a "Put back" button (:76).
- [new] "4 portions", "Use reduces the portions" and the Thaw reminder have no counterpart. A grep for "portion" and "thaw" found only fixtures and prep-line code. The model has a dish and a `madeOn` date only.
- [allergy] The frame shows no allergy flags. The app shows `Chip` caution flags (`FreezerView.swift:118`), the "can't be checked" notes (:121-131), and a footer saying planners see allergy flags in Swap. Dropping these would hide allergy flags.
- [missing] The frame drops the Planned section with "Planned for…" (:45-59) and the "Used up or tossed" section with "Put back" (:60-85).
- [conflict] "Toss" sets the state to `.archived`, and rows stay in the list (no hard delete). That is consistent with the rules. A literal "Use" that only reduces a count would not give the archive state.
- [new] "Chicken thighs · 1 pack" implies a freezer item that is not a library dish. The app requires a library dish (`FreezerAddSheet`, :156-158).
- [state] Not drawn: the empty state, the loading state (`hasLoaded`, :21), and the error line (:16).

**08c Scan a receipt**
- [conflict] The frame draws its own viewfinder with Flash and Auto. The app uses the system `VNDocumentCameraViewController` (`ReceiptScanView.swift:263-299`). "Choose an image" matches `PhotosPicker` (:111); "Take a photo" is hidden if the camera is unsupported (:105).
- [missing] The frame omits the privacy footer, "Foon reads the receipt on this device and doesn't keep the photo" (:115).
- [state] Not drawn:
  - the reading spinner (:81)
  - the error message (:117)
  - the "forwarded" mode, which uses the same view (:38,43)
  - the lapsed-subscription disable (`canEditLists`, `ListsView.swift:63`)

**08d Review receipt**
- [conflict] The frame's Save versus the app's "Confirm" (`ReceiptScanView.swift:162`). Both mean an explicit save; the app does not save on tap.
- [allergy] The frame draws "Milk … Contains milk". The receipt review has no allergen matching. `ReceiptReviewView.swift` shows the matched item name and the printed receipt text only. If this is meant to warn, that is [new]. It must also stay on-device, since receipt lines are not stored.
- [new] The frame's two toggles ("Check off bought items", "Update keep on hand") do not exist. Confirm always does both, and the done screen then asks "Keep X on hand?" (:242).
- [missing] The frame drops these:
  - the per-line "skip" switch (`ReceiptReviewView.swift:66`)
  - the "Didn't recognize" section (:26-34)
  - the item picker and its "Add as a new item" (:80-143)
- [conflict] "Receipt details are not added to people's pages". This is correct, since nothing is stored. The wording is the frame's own.

**08e Receipt forwarding**
- [done] The address display, Copy and Share (`ReceiptForwardingView.swift:58-69`) exist.
- [conflict] The frame's address is `kitchen-receipts@foon.app`. The real address comes from the server, on `in.getfoon.com` (the `DEFAULT_INBOX_DOMAIN` in `supabase/functions/receipt-inbox/inbound.ts`; I did not read the constant's value).
- [missing] The frame drops these:
  - "Addresses you forward from", with a Confirmed or Waiting state (:81-104)
  - "Add an address" with "Send a link to confirm it" (:106-125)
  - "Get a new address" with its confirm dialog (:35,49)
- [allergy] No allergy impact.
- [new] "Recent receipts … Ready to review · 5 items" does not live on this screen. Waiting receipts show on Lists via `ForwardedReceiptsSection` (`Lists/ForwardedReceiptsSection.swift:12-23`), labelled by date, not item count. Item counts are not known until the on-device parse.
- [state] The frame draws none of these:
  - adults-only gating (`ListsView.swift:65`, `household.isAdult`); kids never see the link
  - the lapsed state (`canEdit`)
  - loading (`ProgressView`, :72)
  - the notices and problem messages (:27-31)
  - a pending (unconfirmed) sender
  - "Dismiss" for a forwarded receipt (`ReceiptScanView.swift:144`)
- [conflict] The frame's "Done" does not match: the app is a pushed screen with no Done button.

**Summary of items that need their own issue or a decision**
- The 02c "table agreements" screen is a separate concept from the legal gate and the allergy consent. It needs a data model and a decision on whether it replaces anything. It must not drop the allergy consent.
- Freezer portions and thaw reminders need schema.
- Store mode "Couldn't find it" substitute, skip and note options need schema and product decisions.
- Receipt-line allergen matching is on-device only, so it is a new feature.

---

## Sheets, Library, This Week cards (04, 05a–d, 10)

Audit of main at `608ca0d` (PR #381 merge). Everything below is from reading the code. Paths are under `Foon/` in `/Volumes/AlphabetSoup/Foon/code/foon-meal-planner/.claude/worktrees/qk-handoff`.

**Decisions already made**
- Meal photos are removed everywhere (#346, with #355 follow-ups). Library rows have no photos. No frame draws one, so nothing to flag.
- Meal detail and the Tonight sheet are paused pending #335.
- Library "Favorite of" is Data issue #339.
- Dinner jobs are computed per night from a rotation and nothing is stored (`Core/Dinner/DinnerJobs.swift`). There is no manual assignment.

**04a Swap**
- [done] Three suggestions with reason chips; tapping a row picks it and locks the night (`SwapSheet.swift:~130-160`). Allergy chips sit on every row, including Foon's ideas, freezer and restore rows.
- [missing] Frame drops these sections: held-back-by-food-rules, "From the freezer", quick picks ("Something else"), library search with an inline "Add as a new dish", archived restore, and "Leave it empty". Keep them or put them under a More frame.
- [conflict] The frame's "Choose this dish" radio with a checkmark implies select-then-confirm. The app commits on tap. Allergy flags must stay visible on each row.
- [state] Not drawn: empty suggestions, the "unwinding" warning for Double it, the equipment-held-back footer, the working/disabled state, and the planner-only gate.

**04b What can we make?**
- [conflict] The frame has free-text "Ingredients", "Time" as a menu, and "You have 5 of 6 ingredients. Add one lime." The app (`RescueSheet.swift:195-212`) has a segmented minutes picker and "For Ana, Ben…" as read-only text. Ideas come from stock, freezer and library through `TonightRescue.ideas`. There is no user-typed ingredient input and no "have N of M" count.
- [new] A typed-ingredients input, an editable "Who's eating", and an "Add one lime" shortfall line. The existing "For whom" comes from attendance and is not editable here.
- [missing] "More ideas", "Ask the family" (starts a poll including Takeout), and the freezer/leftovers/backup/quick-pick idea kinds (`RescueSheet.swift:253`).
- [allergy] Allergy chips are on every idea row (`:263`), plus the out-of-date lookup note. The frame draws none, so keep them.
- [state] Not drawn: loading spinner, "Night not found", the member view ("A planner can make one tonight's dinner", `:216`), and the AI-reworded line. That wording is the italic `wording[idea.id]` line, only on devices with the model.
- [conflict] The frame's "Plan it" action is wrong here. The app taps an idea to make it tonight's dinner, with a confirmation if it replaces something.

**04c Plan it**
- [conflict] The app (`PlanItSheet.swift:148-175`) is a night picker only. Tapping a night saves and locks it. The lock footer is "The night stays locked, so Rebuild keeps it" (`:166`).
- [new] The frame's per-plan Effort picker, Cooking claim chooser, "Add missing ingredients" to Shopping, and "Dinner note". Effort, claim and lock exist on night detail (`NightDetailView.swift:96-170`) but not in Plan it. "Add missing ingredients" and a night note are not in this sheet, and I did not search for them elsewhere.
- [allergy] Per-night allergy chips, food-rule warnings and the "this also changes…" Double it warning (`:183-191`) are not in the frame. The frame's "Use a dairy-free topping for Nora" is a free-text note, not a flag. Keep the chips.
- [state] Not drawn: loading, failed, no week, away, no nights left, "week is building", locked-night icon, and replace-planned.
- [new] The Edit rows imply a Save model. The app saves on tap.

**04d Start a poll**
- [conflict] The app (`StartPollSheet.swift`) has a fixed title, "Vote on dinner", and no custom question. The frame says "Start a poll" with a "What sounds good tonight?" text field.
- [conflict] The frame's "Closes: At dinner time" does not exist. The app offers 15, 30 or 60 minutes (`PollRules.durations`, `TonightPoll.swift:133`).
- [conflict] The frame's "Allow more than one choice" is wrong for the current app. Voting is single choice per member (`PollStore.vote(option:)`, `TonightPollSection.swift:73`).
- [conflict] The frame's "Night" picker is wrong. Polls are for tonight only.
- [new] A "People" list as an invite. The app uses everyone home who doesn't eat separately (`PollRules.voters`).
- [missing] Dropped from the frame: the sections "From the freezer", "Backup dinners", "Ideas" and "Quick picks"; the 2–6 option limit (`Start` is disabled outside it); and the preselected ideas from Rescue.
- [done] Allergy chips per option stay (`:135`).
- [state] Not drawn: the member view, a poll already open, fewer than 2 voters.

**05a Quick add**
- [conflict] The app (`QuickAddView.swift`) has only a name and optional ingredients. The toolbar says "Add", not "Save". The frame's "Goes with", "Effort", "Time", "Favorite of", "Allergens" and "Note" are not in the app. Meals have no effort field. Effort belongs to nights (`MealDraft` has none).
- [allergy] The frame's manual "Allergens: Wheat" implies hand-declared allergens. The app derives allergy flags from ingredients (`AllergyMatcher`). This is a design change, not a restyle. File it separately.
- [conflict] "Favorite of Nora" is derived from reactions (#339). A "Choose" control would let someone pick a favorite without a reaction.
- [missing] The ingredient autocomplete and the "Will add" parse preview.
- [done] A name alone is enough to save.

**05b From a link**
- [conflict] The frame shows staged progress and "Review dish". The app (`LinkImportView.swift`) has a "Read recipe" button, then an in-place preview where the name and ingredients are editable, and the toolbar "Add" creates the dish directly.
- [new] Step-cleaning progress ("Cleaning up steps", "Leaving the story behind"). I did not look for model-based step cleanup; treat it as unverified.
- [missing] "Save just the link", "Keep just the name and link", the truncated and caption-guess notes, the scaling note, and the share-sheet entry (`sharedLink`, `fromShareSheet`).
- [allergy] The "Allergy flags only see what's here" truncation footer (`:125`) must stay.
- [done] The original link is kept on the dish.

**05c Dish editor**
- [missing] The frame drops "Made by", "Prep ahead", and the dish's tags as editable (tags are drawn as one read-only line). It also drops "Recipe link" as an editable field (`MealEditorView.swift:30-86`, `prepSection`).
- [conflict] "Allergens: Milk" has no matching editor field. The app derives flags. "Favorites: Nora" is derived (#339), and there is no editor control for it.
- [conflict] Frame "Time and effort 20 min · Rushed" is wrong, since meals have no effort. The app has cook minutes only.
- [conflict] The frame's "Sides" is called "Goes with", and a side can be a library dish or a free item.
- [done] Save is explicit in the app too (`Button("Save")`), so that matches the frame.

**05d Starter dishes**
- [conflict] The frame's multi-select with one "Add" does not match `CatalogBrowserView.swift:79`, which adds one dish per row with an "Add" button. In-library rows show a checkmark.
- [conflict] The "Effort" label ("Rushed") and "3 hours · Full evening" do not exist on catalog dishes. `CatalogDish` has name, category, tags, popular and ingredients, and no time or effort.
- [missing] The category sections, the first-four-ingredients line, the empty state "No ideas yet", and `canAdd` gating (members can only look).
- [allergy] No allergy chip on catalog rows in the app, and the frame's "Check ingredients" does not stand in for one. After adding, flags come from the library. Unverified whether that is acceptable.

**10a Day-of check-in**
- [conflict] The app's check-in card (`CheckInSection.swift:36-53`) is only "Home tonight?" with Home and Not home, for the viewer. The frame is a planner edit screen with who's home, effort, cooking and "Dinner jobs". Those controls live in night detail (`NightDetailView.swift`).
- [new] Per-night manual job assignment ("Set the table: Nora"). Jobs are computed from the rotation. Showing them read-only is fine. Editing is new.
- [done] The planner news ("Ben won't be home tonight", with Expect leftovers and Swap dinner) is `CheckInNewsSection`, not in the frame.
- [state] Not drawn: the "not home" note with "I'll be home", the member view, and the reminder-kind gating (`.checkIn`). Light does not ask.

**10b Tonight poll**
- [new] The frame shows per-option voter names ("2 votes · Ann, Nora"). The app shows counts only (`TonightPollSection.swift:108`).
- [conflict] "Pick one or more" is wrong, since voting is single choice. The frame's "Vote" button is wrong too, because a tap on an option votes immediately.
- [conflict] "Choose when the poll closes" has no app counterpart. Close time is fixed at start. The app has "End the poll" (poll starter or planner).
- [missing] "Voting as" for unclaimed kids, the result card (winner, tie, "Nobody voted", "Find something quick"), and the dismiss.
- [done] "3 of 4 voted" matches the `votedCount` of `voters.count` line, and allergy chips per option stay.

**10c Week recap**
- [conflict] The app's card is "Last week's dinners" (`WeekRecapCard`), shown at the top of This Week until dismissed. Its lines are stats, "Thanks for cooking", tried-new, top dish and forgotten favorite. The frame's "Carry into next week" (Cook tacos again, Keep Tuesday rushed, Pick up black beans) with checkboxes is [new]. The recap is read-only, with no actions.
- [new] "Used from the freezer: Chili · 4 portions" as a recap line. I saw no freezer line in `WeekRecap.Line`, but did not read every case.
- [state] Not drawn: loading/failed (the store is quiet on failure), a quiet week, and the dismissal.

**10d Rating round-up**
- [conflict] The app's four reactions are Favorite, Good, Not for me, Tired of it (`Core/Dinner/ReactionKind.swift`). The frame's "Loved it / Fine / Not for us / Skip" renames them. "Skip" is not `tired_of_it`, and "Not for us" makes a personal reaction sound shared. The "More:" collapse hides three of the four. Keep all four reactions visible, or map the names explicitly.
- [conflict] The frame has a "Save" toolbar button. The app saves on each tap and removes the row (`RatingRoundupViews.swift:82`), with "Done" to close.
- [conflict] "Not rated yet" is a state the app never shows. The app lists only unrated dishes the person was home for.
- [done] "Rate the dish, never the cook" matches the rule in the file's header comment.
- [state] Not drawn: the "All rated. Thanks!" empty state, the load failure with retry, and the "Want these back?" card (`RatingsBackCard`).

---

## Family, Ideas, Kitchen (06, 07, 09)

Audit of origin/main at `608ca0d` (worktree `qk-handoff`). Read-only; I read the code for every claim. Paths are relative to `Foon/Features/`.

**Already decided on main**
- Meal photos are gone (`planning/quiet-kitchen-redesign-plan.md:86`, #346). Dinner memories are the only place photos appear.
- The frames show no photos, so that part matches.

**06a Nora (member detail)** — `Family/MemberDetailView.swift`
- [conflict] The frame has a top-right Edit, a Food block (Allergies, Favorites, Preferences) and a "Kid · Part of the kitchen" subtitle. The app shows Edit only when `editScope != .none` (:89-93).
- [conflict] "Sauce on the side" under Food preferences is shown as an editable member preference. The app has no per-member preference. It has only read-only "How they like it served" notes taken from meals (:267-276). Verdict: [new].
- [new] The frame's "In the kitchen: Dinner jobs", "Home this week" and "Ideas" rows do not exist on the profile. The profile has no per-person dinner jobs, no this-week attendance and no ideas list.
- [missing] The frame drops these existing sections:
  - Status, Age and Planning rows (:125-128)
  - "Eats separately" and "Invite sent" (:129-130)
  - `MemberInviteSection` and `MemberNotificationsSection` (:53, :55)
  - Usual schedule and the repeating away pattern (:135-157)
  - "Would rather skip" (:262)
  - "Trying new things" and "Cooked this month" (:72-83)
- [state] Not drawn:
  - load failed or stale warning for allergies (:57, :63-67, :99-104)
  - allergy scope: parent, own adult and none (:172-178)
  - adult-owned allergies with household not agreed
  - removed member (:31)
  - eats-separately empty copy (:252)
  - AX sizes
- [allergy] The allergy stale/failed notice must stay visible, not behind a tap.
- [done] Allergies sit on the profile and are never behind a tap. Favorites are dishes, not a rating of the person.

**06b Edit a person** — `Family/MemberEditorView.swift`
- [conflict] The frame shows "Parent" and "Planner" as two role toggles for everyone. The app has an Adult/Kid picker, a "Parent" toggle (adults only, :49-51) and a Planning picker of Planner or Member (:57-60). The reaction vocabulary is untouched.
- [conflict] The frame's "Remove from family" sits under More. The app says "Remove from household" (:99), which is a soft remove that keeps history.
- [missing] The frame drops these controls:
  - Eats separately (:66)
  - Status Home or Away with return date (:71-83)
  - Usually-home weekday chips (:88)
  - Repeating away pattern (:174-214)
  - "Delete everything about X" for kids (:108-117, DeleteKidView, the #278 flow)
- [state] Not drawn:
  - the scope-gated sections (name, identity, planning, schedule) when the editor opens on yourself or on someone else
  - the signed-in adult who stays an adult (:44-48)
  - the store.errorMessage section (:119)
  - the "Add member" mode (:128, :140)
  - the confirmation dialog (:155-168)
- [conflict] The frame has Allergies and Preferences "Edit" rows inside the editor, with a single Save. The app's allergy editor is a separate sheet from the profile, not from the editor, and the editor itself has no allergy row. Verdict: the frame implies a new route.

**06c Allergies** — `Family/MemberAllergiesView.swift`, `AllergyEditorModel.swift`
- [allergy] The frame drops the consent flow:
  - the `AllergyConsent.statement` and `HealthDataPolicyLink` (:46-51)
  - the "Agree and save" label when `needsConsent` (:74)
  - `waitsForHouseholdConsent` and the `addBlock` states (:39-45, :93-108)
  
  The frame's "Save" and its footer "Always check the label" do not replace consent. Consent must stay one-tap visible and block the save.
- [new] The frame's "Allergy note: Check sauces and toppings" is a free-text note. The app has only an "Other (like kiwi)" custom allergen field (:54). A note field is new data and needs its own issue.
- [conflict] The frame has an "Other / Add an allergen +" row. The app has custom text, which is equivalent.
- [done] The allergen set matches: the nine allergens (`Core/Allergies/Allergen.swift:5`) plus Other.
- [state] Not drawn: loading, failed with Try again (:28-37), the "own profile" copy (:67), and the save error (:59).

**07a I want…** — `Ideas/IWantSheet.swift`
- [conflict] The frame has Cancel then "Ask". The app's confirm button is "Send" (:133), and the segmented What picker (From our meals, Name it, A link) is replaced by three optional rows.
- [conflict] The frame's "When: Any night" is a dropdown. The app uses a "For a night" toggle plus a date picker (:98-103), clamped by `nightIsAway` (:37).
- [state] Not drawn:
  - the away-night block (:105)
  - the title length limit (:80)
  - the profile loading state (:116)
  - the error (:119)
  - the "From" picker, which shows only when there is more than one asker (:109)
- [done] "From" and the note match, and sending works the same way.

**07b Crab legs (request detail)** — `Ideas/RequestDetailView.swift`
- [conflict] The frame has "Plan it" in the nav bar. The app puts it under the planner-only "What happens next" section (:85-88).
- [new] "Edit idea" has no app equivalent. "Move to later" is roughly "Not this week" (:106) or "Back to Someday" (:115), but only when `canWait` (:104).
- [conflict] "Remove idea" implies deletion. The app archives, in line with the rule against hard-deleting user content (:135).
- [missing] The frame drops these controls:
  - "Open the link" (:81)
  - "Save to library" (:99)
  - "Save for a special occasion" (:111)
  - the non-planner archive for the person who asked (:121)
- [new] "Me too ♥ 2" appears as a list on the detail. In the app, me-too is on the list row (`IdeasView.swift:132`), not the detail.
- [state] Not drawn: the library loading and failed states (:89-97), the "idea is gone" state (:43), and planner vs member gating.

**09a Kitchen**
- [conflict] The frame's "Kitchen" screen holds household name and emoji, People, Invite, Agreements, Food rules, Dinner jobs, Away dates, Saved schedules and Dinner time. The app's `Family/KitchenView.swift` has only equipment toggles (:14), "Show when to start cooking" (:31) and "We keep meat frozen" (:44). It saves on tap.
- [missing] The frame has no equipment list or frozen-meat toggle.
- [new] The household name and emoji are editable here in the frame. I found no rename path in `Features` (grep returned only `DeleteAccountView` and `MemberInviteSection` usage). Verdict: [new], unverified for a server-side route.
- [conflict] The frame has a Save button. Kitchen, Food rules and Dinner jobs save on tap with a `.disabled(isSaving)` guard, so there is nothing to save (`KitchenView.swift:64, :69`).
- [state] Not drawn: planner-only gating (`FamilyView.swift:110`) and the error section.

**09b Food rules** — `Family/FoodRulesView.swift`
- [allergy] "Keep allergy flags visible ✓" is a toggle in the frame. Allergy flags must never be optional. The only real switch is `Family/AllergyAlertsSection.swift:16` (a parent-only toggle that erases allergies, with consent). Do not draw it as a food rule.
- [conflict] The frame's "Meat-free nights 2 each week" stepper does not match the app. The app has Meat, Pork and Shellfish rules, each with a Nights picker (`Core/Planning/FoodRules.swift:8`).
- [new] "Repeat a favorite", "Keep weeknights quick" and "Try something new" are food rules in the frame. The app's repeat and new-dish controls live elsewhere: "New dishes a week" and "Days before a repeat" are Steppers in `Family/RhythmFields.swift:105-108`. "Keep weeknights quick" and "Foods to include" have no setting.
- [new] "Avoid ingredients" and "Foods to include" are unbacked by data.
- [missing] The frame drops the "What this can't do" caveat (:32-38). It is a safety disclaimer and should stay visible.
- [state] Not drawn: the empty "No rule" state, the Lent-Fridays nights, and planner gating.

**09c Dinner jobs** — `Family/DinnerJobsView.swift`
- [conflict] The frame has a Tonight section with a "Change" assignment per job. In the app, assignment is computed with nothing stored (`Core/Dinner/DinnerJobs.swift:43-44`). Verdict: [new], a manual override.
- [conflict] The frame's "Default rotation: Ann ↔ Ben" is [new]. The app takes turns by id among whoever is home.
- [new] "Rotate each week" and "Anyone can offer: I'll cook" as options have no settings. Cook claims exist (`Week/NightClaimSection.swift`), but not as a toggle.
- [missing] The frame drops these controls:
  - the Which jobs toggles (:17); the app has three jobs, including "Clear the table" (`DinnerJobs.swift:6`)
  - "Who takes turns" (:30-37)
  - the eats-separately note (:41)
- [conflict] The frame's Edit button conflicts with the app saving on tap.
- [state] Not drawn: the empty "Off" state and the error.

**09d Away dates** — `Family/AwayDatesView.swift`
- [conflict] The frame's "Who: Ben" is per person, so the app's whole-household model does not match. The app marks the whole household away (:3). Per-person away is separate (`MemberEditorView`).
- [conflict] "Which meals: Dinner" and the "Skip in meal counts / Pause dinner jobs" toggles are not in the app. Verdict: [new].
- [missing] The frame drops the confirmation dialog (:71-77), the remove action (:32) and the last-night limit (:81).
- [conflict] The frame has an "Add" button with "Edit" per row. The app has "Add away dates" and Remove, and no edit.
- [state] Not drawn: the empty state, the error, and week-impact copy.

**09e Saved schedules** — `Family/AttendanceTemplatesView.swift`
- [conflict] The frame shows named schedules like "School week" with "Apply". The app does the same in spirit. It switches with "Switch schedules" (:93), not "Apply", and it is parent-only (`FamilyView.swift:100`).
- [conflict] The frame's per-day rows (Monday normal, Tuesday rushed) with Edit are [new]. The app saves everyone's usual nights home, as in the "Save today's schedule" row (:34), and has no per-night effort templates.
- [conflict] "Applying a schedule keeps locked nights" differs from the app. It affects weeks started from now on, and started weeks stay as they are (:30).
- [missing] The frame drops Delete (:134), the "Replace" confirmation (:68), the in-use check (:123) and the unsaved warning (:100).
- [state] Not drawn: the empty state and the parent-only gate.

**09f Year in dinners** — `Family/YearRecapView.swift`
- [done] Mostly matches: a heading with "so far", stat lines, top dishes, thanks and tried-new.
- [conflict] A "Share" button is [new] (none in the app). "Most requested" and "A little less deciding" are [new] data. "New favorite" is unverified.
- [state] The frame shows only the loaded state. The app also has loading, failed, and an empty year (:75-87). The empty year is intentionally not framed as a lack.

**09g Dinner memories** — `Family/DinnerMemoriesView.swift`
- [conflict] The frame shows a dish + name + quote list with "Add a memory" and "Just words, first names and emoji". The app has no notes. It is a read-only list of this device's photo-library photos from dinner nights (:3-4, :72).
- [new] Written memories would need new storage, a new table and RLS, and a privacy review. The app's rule is that photos are device-only and never uploaded (`planning/…:87`, CLAUDE.md rule 4). The frame's "no photos" is a conflict with the only photos the app shows.
- [state] Not drawn: the permission and "Show dinner photos" toggle (:79), empty, load failure, and kids.

**FamilyView entry points no frame covers** (`Family/FamilyView.swift`)
- Household header and subscription line (:31-40), "Start your real family" (:43)
- `AgreementCardsSection` (:50), `FamilyStatsSection` (:52), `EngagementSection` (planner only, :69)
- "Rhythm and planning mix" sheet (:84)
- `AllergyAlertsSection` (:142), `ReminderSettingsSection` (:144), `EmailPreferencesSection` (:147), `CalendarSettingsSection` (:152)
- Plan activity (:155), `ShowTipsAgainSection` (:160), the "Cooked this month" credit (:182-207), `SubscriptionSection` (:208)
- "What Foon keeps", privacy and health-data links, Export, Delete household and Delete account (:211-222)
- Sign out and Sign out of all devices (:240-244)
- Add member toolbar (:285)
- Debug items (`#if DEBUG || FOON_QA`, :162)

**Cross-cutting**
- The frames all use a Save button. On main, Kitchen, Food rules, Dinner jobs and Away dates apply on tap. Only the editors (member, allergies) and the I-want sheet have a save/confirm button.
- Every control the frames drop should go under a More menu per the product rule. Candidates: the member-editor controls and the "Remove idea" semantic (Archive).
