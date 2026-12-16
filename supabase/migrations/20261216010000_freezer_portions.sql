-- Freezer portions (#408). A freezer item can say how many portions are left; blank means "some", and an item with none
-- recorded behaves exactly as it did.
-- 1. freezer_stash.portions: null (unknown) or 1 to 99. Written only through the functions below, like the rest of the table.
-- 2. add_to_freezer takes an optional portion count. The old three-argument form is dropped so a call with three named
--    arguments still resolves (to this one, portions defaulting to null) rather than being ambiguous.
-- 3. use_freezer_portion: "Use one". Anyone in the family. With more than one left it takes one off; the last one (or an
--    item with no count) marks the item used up. A used-up item keeps its count, so Put back returns what it was.
-- 4. use_freezer_item (planning a night from the stash) takes one portion when there's more than one: the item stays in
--    the freezer with one fewer, and a new row for the portion on the night (state 'used', 1 portion) carries the night's
--    link, so changing the night puts that portion back as a row of its own and the link, undo, and log rules that already
--    exist keep working on a single row. An item with one or no recorded portion is used whole, as before.
-- Nothing here holds words, so there's nothing of a kid's to erase; erase_household and export_household already cover the
-- table.

alter table public.freezer_stash
  add column portions integer,
  add constraint freezer_stash_portions_range check (portions is null or portions between 1 and 99);

drop function public.add_to_freezer(uuid, uuid, date);

create function public.add_to_freezer(target_household uuid, target_meal uuid, made date, portions integer default null)
returns public.freezer_stash
language plpgsql security definer set search_path = ''
as $$
declare
  added public.freezer_stash;
begin
  if not public.is_household_member(target_household) then
    raise exception 'only the family adds to its freezer' using errcode = '42501';
  end if;
  if not exists (select 1 from public.meals m where m.id = target_meal and m.household_id = target_household) then
    raise exception 'no dish %', target_meal using errcode = 'P0002';
  end if;
  if made is null or not isfinite(made) or made > public.household_today(target_household) then
    raise exception 'a dish in the freezer has been made' using errcode = '22023';
  end if;
  if portions is not null and portions not between 1 and 99 then
    raise exception 'portions are 1 to 99, or left blank' using errcode = '22023';
  end if;
  insert into public.freezer_stash (household_id, meal_id, made_on, portions)
  values (target_household, target_meal, made, add_to_freezer.portions)
  returning * into added;
  return added;
end;
$$;

revoke execute on function public.add_to_freezer(uuid, uuid, date, integer) from public, anon;
grant execute on function public.add_to_freezer(uuid, uuid, date, integer) to authenticated;

create function public.use_freezer_portion(target_item uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  item public.freezer_stash;
begin
  select * into item from public.freezer_stash s
  where s.id = target_item and public.is_household_member(s.household_id) for update;
  if item.id is null then
    raise exception 'no item %', target_item using errcode = 'P0002';
  end if;
  if item.state <> 'in' then
    raise exception 'that item has already gone' using errcode = 'FD002';
  end if;
  if item.portions > 1 then
    update public.freezer_stash set portions = portions - 1 where id = item.id;
  else
    update public.freezer_stash set state = 'used', state_changed_at = now() where id = item.id;
  end if;
end;
$$;

revoke execute on function public.use_freezer_portion(uuid) from public, anon;
grant execute on function public.use_freezer_portion(uuid) to authenticated;

-- As in 20261030220000_double_it_freezer.sql, except where it takes a portion.
create or replace function public.use_freezer_item(target_night uuid, target_item uuid, night_reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  night public.plan_nights;
  item public.freezer_stash;
  today date;
begin
  select * into night from public.plan_nights n
  where n.id = target_night and public.is_household_member(n.household_id) for update;
  if night.id is null then
    raise exception 'no night %', target_night using errcode = 'P0002';
  end if;
  if not public.is_household_planner(night.household_id) then
    raise exception 'only planners plan a night' using errcode = '42501';
  end if;
  select * into item from public.freezer_stash s
  where s.id = target_item and s.household_id = night.household_id for update;
  if item.id is null then
    raise exception 'no item %', target_item using errcode = 'P0002';
  end if;
  if item.state <> 'in' then
    raise exception 'that item has already gone' using errcode = 'FD002';
  end if;
  if item.made_on > night.date
     or not exists (select 1 from public.meals m where m.id = item.meal_id and m.status in ('active', 'trial')) then
    raise exception 'that item can''t go on that night' using errcode = 'FD003';
  end if;
  today := public.household_today(night.household_id);
  if (night.date > today or (night.date = today and night.meal_id is null and night.quick_pick is null))
     and public.household_away_on(night.household_id, night.date) then
    raise exception 'the family is away that night' using errcode = '22023';
  end if;

  perform public.unwind_leftovers_night(l.id) from public.plan_nights l where l.leftovers_from = night.id;
  if item.portions > 1 then
    update public.freezer_stash set portions = portions - 1 where id = item.id;
    insert into public.freezer_stash (household_id, meal_id, made_on, state, state_changed_at, portions)
    values (item.household_id, item.meal_id, item.made_on, 'used', now(), 1)
    returning * into item;
  else
    update public.freezer_stash set state = 'used', state_changed_at = now() where id = item.id;
  end if;
  update public.plan_nights
  set meal_id = item.meal_id, quick_pick = null, reason = left(nullif(btrim(night_reason), ''), 80), locked = true,
      stash_item_id = item.id
  where id = night.id;
end;
$$;
