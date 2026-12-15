-- A note on a night (#406). Anyone in the family adds a short note to a night ("Dinner at Grandma's", "Nora has practice till
-- 6"), so context lives on the plan instead of in texts to the planner.
-- 1. plan_nights.note: up to 120 characters, enforced here and not only in the app. It belongs to the night, not the dish,
--    so Build my week, Swap and the other pick writers never touch it: none of them names the column.
-- 2. set_night_note is the only way to write it. Planners alone have update rights on the night, and a note is for any
--    member, so it's a security definer function that checks membership itself and writes nothing but the note. Today and
--    later nights only: a note on a dinner that's over has nothing left to say.
-- 3. The change is logged in plan_changes (kind 'note', or 'note_undo' when it came from Undo) with the words before and
--    after, and who wrote it, so it shows in Recent changes. Those entries keep the pick columns as the night holds them,
--    and are never restorable as a pick: undo_plan_change refuses them, and no longer counts them as the night having
--    moved, so a note added after a Swap leaves that Swap undoable by a planner.
-- 4. undo_night_note puts the words back. Any member, since any member may write one. Only the night's newest note change,
--    only while the night still holds what it wrote.
-- A note a withdrawn or deleted kid wrote stays on the night with the family, like their list lines; their entries in the
-- log go with the rest of what they did (the existing retention and delete-kid rules remove plan_changes by actor).
--
-- Errors the app words itself: FD012 the note has changed since this entry; FD013 this one can't be undone; FD030 that
-- night's over.

alter table public.plan_nights
  add column note text check (note is null or char_length(note) between 1 and 120);

alter table public.plan_changes
  add column before_note text check (before_note is null or char_length(before_note) <= 120),
  add column after_note text check (after_note is null or char_length(after_note) <= 120);

alter table public.plan_changes drop constraint plan_changes_kind_check;
alter table public.plan_changes add constraint plan_changes_kind_check
  check (kind in ('pick', 'doubled', 'undo_double', 'freezer', 'away', 'follow', 'undo', 'note', 'note_undo'));

create function public.set_night_note(target_night uuid, new_note text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  night public.plan_nights;
  cleaned text := nullif(btrim(new_note), '');
begin
  select * into night from public.plan_nights n where n.id = target_night and public.is_household_member(n.household_id)
  for update;
  if night.id is null then
    raise exception 'no night %', target_night using errcode = 'P0002';
  end if;
  if public.my_member_id(night.household_id) is null then
    raise exception 'no profile in this household' using errcode = '42501';
  end if;
  if night.date < public.household_today(night.household_id) then
    raise exception 'that night is over' using errcode = 'FD030';
  end if;
  -- The check on the column words a too-long note as 23514; saying it here keeps the message plain.
  if char_length(cleaned) > 120 then
    raise exception 'a note is at most 120 characters' using errcode = '23514';
  end if;

  update public.plan_nights set note = cleaned where id = night.id and note is distinct from cleaned;
end;
$$;

revoke execute on function public.set_night_note(uuid, text) from public, anon;
grant execute on function public.set_night_note(uuid, text) to authenticated;

create function public.plan_nights_log_note()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.plan_changes (household_id, night_id, actor_member_id, kind, before_meal_id, before_quick_pick,
                                   before_locked, after_meal_id, after_quick_pick, after_locked, restorable,
                                   before_note, after_note)
  values (new.household_id, new.id, public.my_member_id(new.household_id),
          case when current_setting('foon.plan_change_source', true) = 'note_undo' then 'note_undo' else 'note' end,
          new.meal_id, new.quick_pick, new.locked, new.meal_id, new.quick_pick, new.locked, false, old.note, new.note);
  return null;
exception when others then
  raise warning 'note change not logged for night %: %', new.id, sqlerrm;
  return null;
end;
$$;

revoke execute on function public.plan_nights_log_note() from public, anon, authenticated;

create trigger plan_nights_note_logged after update of note on public.plan_nights
  for each row when (old.note is distinct from new.note)
  execute function public.plan_nights_log_note();

create function public.undo_night_note(target_change bigint)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  change public.plan_changes;
  night public.plan_nights;
begin
  select * into change from public.plan_changes c where c.id = target_change and public.is_household_member(c.household_id);
  if change.id is null then
    raise exception 'no change %', target_change using errcode = 'P0002';
  end if;
  if change.kind <> 'note' then
    raise exception 'this change can''t be undone' using errcode = 'FD013';
  end if;

  select * into night from public.plan_nights where id = change.night_id for update;
  if exists (select 1 from public.plan_changes c where c.night_id = night.id and c.id > change.id and c.kind in ('note', 'note_undo'))
     or night.note is distinct from change.after_note then
    raise exception 'that note has changed since this entry' using errcode = 'FD012';
  end if;
  if night.date < public.household_today(night.household_id) then
    raise exception 'that night is over' using errcode = 'FD030';
  end if;

  perform set_config('foon.plan_change_source', 'note_undo', true);
  update public.plan_nights set note = change.before_note where id = night.id;
  perform set_config('foon.plan_change_source', '', true);
end;
$$;

revoke execute on function public.undo_night_note(bigint) from public, anon;
grant execute on function public.undo_night_note(bigint) to authenticated;

-- As it was, except that a note entry isn't the night moving, and isn't a pick to put back.
create or replace function public.undo_plan_change(target_change bigint)
returns void
language plpgsql security invoker set search_path = ''
as $$
declare
  change public.plan_changes;
  night public.plan_nights;
begin
  select * into change from public.plan_changes where id = target_change;
  if change.id is null then
    raise exception 'no change %', target_change using errcode = 'P0002';
  end if;
  if not public.is_household_planner(change.household_id) then
    raise exception 'only planners undo a change' using errcode = '42501';
  end if;

  select * into night from public.plan_nights where id = change.night_id for update;

  if exists (select 1 from public.plan_changes c
             where c.night_id = night.id and c.id > change.id and c.kind not in ('note', 'note_undo'))
     or (night.meal_id, night.quick_pick, night.locked)
        is distinct from (change.after_meal_id, change.after_quick_pick, change.after_locked) then
    raise exception 'that night has moved since this change' using errcode = 'FD012';
  end if;
  if not change.restorable
     or night.date < public.household_today(night.household_id)
     or exists (select 1 from public.meal_logs l where l.night_id = night.id)
     or night.leftovers_from is not null or night.stash_item_id is not null
     or exists (select 1 from public.plan_nights l where l.leftovers_from = night.id)
     or (change.before_meal_id is not null
         and not exists (select 1 from public.meals m where m.id = change.before_meal_id and m.status in ('active', 'trial'))) then
    raise exception 'this change can''t be undone' using errcode = 'FD013';
  end if;
  if public.household_away_on(night.household_id, night.date) then
    raise exception 'the family is away that night' using errcode = '22023';
  end if;

  perform set_config('foon.plan_change_source', 'undo', true);
  update public.plan_nights
  set meal_id = change.before_meal_id, quick_pick = change.before_quick_pick, reason = null, locked = change.before_locked
  where id = night.id;
  perform set_config('foon.plan_change_source', '', true);
end;
$$;
