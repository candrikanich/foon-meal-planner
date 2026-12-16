-- Move a dish to another night (#407). Today moving a dish takes two swaps; this does it in one write.
-- 1. move_dish(from, to, what the device saw on both) puts the dish on the other night of the same week. An empty night
--    just takes it; a night holding something trades places with it, so the pair of nights is one write that is its own
--    inverse. What travels with the dish: its pick, the chip saying why it's there, its lock, the freezer item it came
--    from, the leftovers night planned from it (Double it), the lines of the weekly list it's on (list_item_nights), and the
--    request planned on it. Sides, allergy flags and serving notes belong to the dish, so they follow without being touched.
--    What stays with the night: who's home, effort, dinner time, and an offer to cook it.
--    Refused: another week's night, one before the household's today, a logged dinner, an event night, a leftovers night
--    (move its dish), a locked destination, an away destination, and a pair that would put leftovers before their dish.
--    A planner may move a locked dish; it takes its lock with it, so the night it left is open again.
-- 2. One entry in the log: the plan_changes trigger writes a row per night, kind 'move', sharing created_at. Undo is
--    undo_plan_change on either row. It checks both nights still hold what the pair says and that neither has changed
--    since, then trades them back through the same write. Undoing an undo isn't offered: moving again is there.
-- 3. The move leaves the list's lines alone. It only keeps each line's nights right, so plans.list_stale stays as it was.
--
-- Errors the app words itself: FD001 a night isn't what this device saw, or the pair can't trade; FD003 a freezer dish
-- can't go on that night (it wasn't made yet); FD012 a night has moved since this entry; FD013 it can't be undone.

alter table public.plan_changes drop constraint plan_changes_kind_check;
alter table public.plan_changes add constraint plan_changes_kind_check
  check (kind in ('pick', 'doubled', 'undo_double', 'freezer', 'away', 'follow', 'undo', 'move', 'undo_move',
                 'note', 'note_undo'));

-- As before, and a move that only ended or re-pointed a link on a night (not its pick) isn't an entry of its own.
create or replace function public.plan_nights_log_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  source text := nullif(current_setting('foon.plan_change_source', true), '');
  pick_changed boolean := (new.meal_id, new.quick_pick) is distinct from (old.meal_id, old.quick_pick);
  change_kind text;
  linked date;
begin
  change_kind := case
    when source is not null then source
    when new.leftovers_from is not null and old.leftovers_from is null then 'doubled'
    -- Taken out again by a corrected log (a trigger, with no pick changing) isn't anyone planning it.
    when new.stash_item_id is not null and new.stash_item_id is distinct from old.stash_item_id
         and pg_trigger_depth() = 1 then 'freezer'
    when pick_changed then 'pick'
  end;
  -- Only a link ended, and the pick stays: a past night, or a leftovers night going back to leftovers.
  if change_kind is null
     or (change_kind in ('follow', 'away', 'undo', 'move', 'undo_move') and not pick_changed) then
    return null;
  end if;

  if change_kind = 'doubled' then
    select date into linked from public.plan_nights where id = new.leftovers_from;
  elsif change_kind = 'follow' and old.leftovers_from is not null then
    select date into linked from public.plan_nights where id = old.leftovers_from;
  end if;

  insert into public.plan_changes (household_id, night_id, actor_member_id, kind, linked_date, before_meal_id,
                                   before_quick_pick, before_locked, after_meal_id, after_quick_pick,
                                   after_locked, restorable)
  values (new.household_id, new.id,
          case when change_kind in ('follow', 'away') then null else public.my_member_id(new.household_id) end,
          change_kind, linked, old.meal_id, old.quick_pick, old.locked, new.meal_id, new.quick_pick, new.locked,
          change_kind = 'pick' and old.leftovers_from is null and old.stash_item_id is null
            and not exists (select 1 from public.plan_nights l where l.leftovers_from = new.id));
  return null;
exception when others then
  raise warning 'plan change not logged for night %: %', new.id, sqlerrm;
  return null;
end;
$$;

-- Trades what two nights of one week hold, and everything that goes with a dish. Not callable by anyone: move_dish and
-- undo_plan_change check who's asking, and hold both nights, before they get here.
-- Order matters. The links are cleared first and set again after, since a night has at most one leftovers night and one
-- freezer item (unique indexes), and the pick triggers that unwind a link on a dish change then have nothing to unwind.
create function public.swap_night_contents(night_a uuid, night_b uuid, source text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.plan_nights;
  b public.plan_nights;
  later_a uuid;
  later_a_date date;
  later_b uuid;
  later_b_date date;
  today date;
  was_stale boolean;
  held jsonb;
  prior_source text := current_setting('foon.plan_change_source', true);
begin
  select * into a from public.plan_nights where id = night_a;
  select * into b from public.plan_nights where id = night_b;
  today := public.household_today(a.household_id);

  if a.id is null or b.id is null or a.id = b.id or a.plan_id is distinct from b.plan_id then
    raise exception 'both nights are in the same week' using errcode = 'FD001';
  end if;
  if a.date < today or b.date < today or a.effort = 'event' or b.effort = 'event'
     or a.leftovers_from is not null or b.leftovers_from is not null
     or exists (select 1 from public.meal_logs l where l.night_id in (a.id, b.id)) then
    raise exception 'those nights can''t trade' using errcode = 'FD001';
  end if;

  select n.id, n.date into later_a, later_a_date from public.plan_nights n where n.leftovers_from = a.id;
  select n.id, n.date into later_b, later_b_date from public.plan_nights n where n.leftovers_from = b.id;
  if later_a_date <= b.date or later_b_date <= a.date then
    raise exception 'leftovers go on a later night than their dish' using errcode = 'FD001';
  end if;
  if exists (select 1 from public.freezer_stash s where s.id = a.stash_item_id and s.made_on > b.date)
     or exists (select 1 from public.freezer_stash s where s.id = b.stash_item_id and s.made_on > a.date) then
    raise exception 'that freezer dish wasn''t made yet' using errcode = 'FD003';
  end if;
  -- A night taking a dinner can't be away, as plan_nights_refuse_away says of the app's own writes. Tonight's dinner,
  -- already there, stays where it is.
  if (b.meal_id is not null or b.quick_pick is not null)
     and (a.date > today or (a.date = today and a.meal_id is null and a.quick_pick is null))
     and public.household_away_on(a.household_id, a.date) then
    raise exception 'the family is away that night' using errcode = '22023';
  end if;
  if (a.meal_id is not null or a.quick_pick is not null)
     and (b.date > today or (b.date = today and b.meal_id is null and b.quick_pick is null))
     and public.household_away_on(b.household_id, b.date) then
    raise exception 'the family is away that night' using errcode = '22023';
  end if;

  select list_stale into was_stale from public.plans where id = a.plan_id;
  perform set_config('foon.plan_change_source', source, true);

  update public.plan_nights set leftovers_from = null where id in (later_a, later_b);
  update public.plan_nights set stash_item_id = null where id in (a.id, b.id) and stash_item_id is not null;

  update public.plan_nights n
  set meal_id = o.meal_id, quick_pick = o.quick_pick, reason = o.reason, locked = o.locked
  from (values (a.id, b.meal_id, b.quick_pick, b.reason, b.locked),
               (b.id, a.meal_id, a.quick_pick, a.reason, a.locked)) as o (id, meal_id, quick_pick, reason, locked)
  where n.id = o.id;

  update public.plan_nights
  set stash_item_id = case id when a.id then b.stash_item_id else a.stash_item_id end
  where id in (a.id, b.id);
  update public.plan_nights
  set leftovers_from = case id when later_a then b.id else a.id end
  where id in (later_a, later_b);

  -- The list's lines say which nights' dishes they're for. A night's dish moved, so its lines move with it. Collected
  -- first: a line can sit on both nights, and a swap in place would meet its own primary key.
  select coalesce(jsonb_agg(jsonb_build_object('line', list_item_id, 'night', plan_night_id)), '[]') into held
  from public.list_item_nights where plan_night_id in (a.id, b.id);
  delete from public.list_item_nights where plan_night_id in (a.id, b.id);
  insert into public.list_item_nights (household_id, list_item_id, plan_night_id)
  select a.household_id, (r ->> 'line')::uuid, case when (r ->> 'night')::uuid = a.id then b.id else a.id end
  from jsonb_array_elements(held) as r;

  update public.requests
  set planned_night_id = case planned_night_id when a.id then b.id else a.id end
  where planned_night_id in (a.id, b.id);

  update public.plans set list_stale = was_stale where id = a.plan_id and list_stale is distinct from was_stale;
  perform set_config('foon.plan_change_source', coalesce(prior_source, ''), true);
end;
$$;

revoke execute on function public.swap_night_contents(uuid, uuid, text) from public, anon, authenticated;

-- The device says what it saw on both nights, so a stale phone is refused rather than trading something it never saw.
create function public.move_dish(from_night uuid, to_night uuid, expected_from_meal uuid,
                                 expected_from_pick public.quick_pick, expected_to_meal uuid,
                                 expected_to_pick public.quick_pick)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  a public.plan_nights;
  b public.plan_nights;
begin
  select * into a from public.plan_nights n where n.id = from_night and public.is_household_member(n.household_id);
  if a.id is null then
    raise exception 'no night %', from_night using errcode = 'P0002';
  end if;
  if not public.is_household_planner(a.household_id) then
    raise exception 'only planners move a dish' using errcode = '42501';
  end if;

  -- Under one order, so two planners moving at once can't deadlock.
  perform 1 from public.plan_nights n where n.id in (from_night, to_night) and n.household_id = a.household_id
  order by n.id for update;
  select * into a from public.plan_nights where id = from_night;
  select * into b from public.plan_nights where id = to_night and household_id = a.household_id;
  if b.id is null then
    raise exception 'no night %', to_night using errcode = 'P0002';
  end if;

  if (a.meal_id, a.quick_pick) is distinct from (expected_from_meal, expected_from_pick)
     or (b.meal_id, b.quick_pick) is distinct from (expected_to_meal, expected_to_pick) then
    raise exception 'a night isn''t what this device saw' using errcode = 'FD001';
  end if;
  if (a.meal_id is null and a.quick_pick is null)
     or (a.meal_id, a.quick_pick) is not distinct from (b.meal_id, b.quick_pick) or b.locked then
    raise exception 'nothing to move, or nowhere to put it' using errcode = 'FD001';
  end if;

  perform public.swap_night_contents(a.id, b.id, 'move');
end;
$$;

revoke execute on function public.move_dish(uuid, uuid, uuid, public.quick_pick, uuid, public.quick_pick) from public, anon;
grant execute on function public.move_dish(uuid, uuid, uuid, public.quick_pick, uuid, public.quick_pick) to authenticated;

-- Puts a move back: both nights, as they were. Reached through undo_plan_change from either night's row. Security definer
-- for the trade, so it asks for itself who's calling: undo_plan_change runs as the caller.
create function public.undo_move_dish(target_change bigint)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  change public.plan_changes;
  other public.plan_changes;
  entry public.plan_changes;
  night public.plan_nights;
  siblings integer;
begin
  select * into change from public.plan_changes c
  where c.id = target_change and public.is_household_member(c.household_id);
  if change.id is null then
    raise exception 'no change %', target_change using errcode = 'P0002';
  end if;
  if not public.is_household_planner(change.household_id) then
    raise exception 'only planners undo a change' using errcode = '42501';
  end if;
  select count(*) into siblings from public.plan_changes c
  where c.household_id = change.household_id and c.kind = 'move' and c.created_at = change.created_at
    and c.id <> change.id;
  if siblings <> 1 then
    raise exception 'this change can''t be undone' using errcode = 'FD013';
  end if;
  select * into other from public.plan_changes c
  where c.household_id = change.household_id and c.kind = 'move' and c.created_at = change.created_at
    and c.id <> change.id;

  perform 1 from public.plan_nights n where n.id in (change.night_id, other.night_id) order by n.id for update;

  for entry in select * from public.plan_changes c where c.id in (change.id, other.id) loop
    select * into night from public.plan_nights where id = entry.night_id;
    -- A note on the night isn't the night moving (#406), and a move leaves the note where it is: it's about the night.
    if exists (select 1 from public.plan_changes c
               where c.night_id = night.id and c.id > entry.id and c.kind not in ('note', 'note_undo'))
       or (night.meal_id, night.quick_pick, night.locked)
          is distinct from (entry.after_meal_id, entry.after_quick_pick, entry.after_locked) then
      raise exception 'that night has moved since this change' using errcode = 'FD012';
    end if;
    if night.date < public.household_today(night.household_id)
       or exists (select 1 from public.meal_logs l where l.night_id = night.id)
       or (entry.before_meal_id is not null
           and not exists (select 1 from public.meals m
                           where m.id = entry.before_meal_id and m.status in ('active', 'trial'))) then
      raise exception 'this change can''t be undone' using errcode = 'FD013';
    end if;
  end loop;

  perform public.swap_night_contents(change.night_id, other.night_id, 'undo_move');
end;
$$;

revoke execute on function public.undo_move_dish(bigint) from public, anon;
grant execute on function public.undo_move_dish(bigint) to authenticated;

-- As #406 left it (a note entry isn't the night moving, and isn't a pick to put back), and a move goes back through
-- undo_move_dish.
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
  if change.kind = 'move' then
    perform public.undo_move_dish(change.id);
    return;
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
