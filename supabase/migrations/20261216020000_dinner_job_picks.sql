-- Hand-picked dinner jobs and a rotation choice (#409).
-- 1. plan_nights.job_picks: {"dishes": "<member id>"}, who a planner handed a job to for that one night. The rotation is still
--    worked out on the device (DinnerJobs) from the week as if nothing had been picked, and the picks are laid over it, so a
--    pick changes only its night and the turns after it come out as they would have. A pick that no longer fits (the job is off,
--    the person's gone, the night has no jobs) is ignored on the device and left here, so it comes back if the plan does.
--    It belongs to the night, so Build my week, Swap and the other pick writers never touch it: none of them names the column.
-- 2. set_dinner_job_pick is the only way to write it (planners; today and later nights; a job that's on; someone in the
--    household who hasn't been removed), and null puts the night back in the rotation. The column has no update grant.
-- 3. The change is logged in plan_changes (kind 'job', or 'job_undo' from Undo) with the picks before and after, so it shows in
--    Recent changes. Like a note it isn't a pick and isn't restorable: undo_plan_change looks past it, so a hand pick after a
--    Swap leaves that Swap undoable. undo_job_pick puts the picks back: planners, the night's newest job change only, only
--    while the night still holds what it wrote.
-- 4. households.settings.dinner_jobs.rotation: 'night' (today's behavior, the default) or 'week'. Written only by
--    set_dinner_job_rotation, under the same lock as the other two writers, so a settings save from a stale phone can't touch it.
-- A pick names a person and holds no words of their own. When a profile is deleted its id is taken out of every pick and log
-- entry (clear_member_job_picks); an anonymized or withdrawn kid stays in the family under the name the family already sees.
--
-- Errors the app words itself: FD012 the picks have changed since this entry; FD013 this one can't be undone; FD030 that
-- night's over.

alter table public.plan_nights
  add column job_picks jsonb not null default '{}' check (jsonb_typeof(job_picks) = 'object');

alter table public.plan_changes
  add column before_job_picks jsonb check (before_job_picks is null or jsonb_typeof(before_job_picks) = 'object'),
  add column after_job_picks jsonb check (after_job_picks is null or jsonb_typeof(after_job_picks) = 'object');

alter table public.plan_changes drop constraint plan_changes_kind_check;
alter table public.plan_changes add constraint plan_changes_kind_check
  check (kind in ('pick', 'doubled', 'undo_double', 'freezer', 'away', 'follow', 'undo', 'move', 'undo_move',
                  'note', 'note_undo', 'job', 'job_undo'));

create function public.set_dinner_job_pick(target_night uuid, job text, target_member uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  night public.plan_nights;
begin
  select * into night from public.plan_nights n where n.id = target_night and public.is_household_member(n.household_id)
  for update;
  if night.id is null then
    raise exception 'no night %', target_night using errcode = 'P0002';
  end if;
  if not public.is_household_planner(night.household_id) then
    raise exception 'only planners hand out dinner jobs' using errcode = '42501';
  end if;
  if job is null or job not in ('set_table', 'clear_table', 'dishes') then
    raise exception 'not a dinner job Foon knows' using errcode = '22023';
  end if;
  if night.date < public.household_today(night.household_id) then
    raise exception 'that night is over' using errcode = 'FD030';
  end if;
  if not exists (select 1 from public.households h
                 where h.id = night.household_id and jsonb_typeof(h.settings -> 'dinner_jobs' -> 'jobs') = 'array'
                   and h.settings -> 'dinner_jobs' -> 'jobs' ? job) then
    raise exception 'that job is off' using errcode = '22023';
  end if;
  if target_member is not null
     and not exists (select 1 from public.members m
                     where m.id = target_member and m.household_id = night.household_id and m.status <> 'removed') then
    raise exception 'no member %', target_member using errcode = 'P0002';
  end if;

  update public.plan_nights n
  set job_picks = case when target_member is null then n.job_picks - job
                       else n.job_picks || jsonb_build_object(job, target_member) end
  where n.id = night.id;
end;
$$;

revoke execute on function public.set_dinner_job_pick(uuid, text, uuid) from public, anon;
grant execute on function public.set_dinner_job_pick(uuid, text, uuid) to authenticated;

create function public.plan_nights_log_job_picks()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  -- Taking a deleted profile out of the picks isn't someone changing them, and mustn't write them into the log.
  if current_setting('foon.plan_change_source', true) = 'job_erase' then
    return null;
  end if;
  insert into public.plan_changes (household_id, night_id, actor_member_id, kind, before_meal_id, before_quick_pick,
                                   before_locked, after_meal_id, after_quick_pick, after_locked, restorable,
                                   before_job_picks, after_job_picks)
  values (new.household_id, new.id, public.my_member_id(new.household_id),
          case when current_setting('foon.plan_change_source', true) = 'job_undo' then 'job_undo' else 'job' end,
          new.meal_id, new.quick_pick, new.locked, new.meal_id, new.quick_pick, new.locked, false,
          old.job_picks, new.job_picks);
  return null;
exception when others then
  raise warning 'job pick not logged for night %: %', new.id, sqlerrm;
  return null;
end;
$$;

revoke execute on function public.plan_nights_log_job_picks() from public, anon, authenticated;

create trigger plan_nights_job_picks_logged after update of job_picks on public.plan_nights
  for each row when (old.job_picks is distinct from new.job_picks)
  execute function public.plan_nights_log_job_picks();

create function public.undo_job_pick(target_change bigint)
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
  if not public.is_household_planner(change.household_id) then
    raise exception 'only planners undo a dinner job pick' using errcode = '42501';
  end if;
  if change.kind <> 'job' then
    raise exception 'this change can''t be undone' using errcode = 'FD013';
  end if;

  select * into night from public.plan_nights where id = change.night_id for update;
  if exists (select 1 from public.plan_changes c where c.night_id = night.id and c.id > change.id and c.kind in ('job', 'job_undo'))
     or night.job_picks is distinct from change.after_job_picks then
    raise exception 'those jobs have changed since this entry' using errcode = 'FD012';
  end if;
  if night.date < public.household_today(night.household_id) then
    raise exception 'that night is over' using errcode = 'FD030';
  end if;

  perform set_config('foon.plan_change_source', 'job_undo', true);
  update public.plan_nights set job_picks = coalesce(change.before_job_picks, '{}') where id = night.id;
  perform set_config('foon.plan_change_source', '', true);
end;
$$;

revoke execute on function public.undo_job_pick(bigint) from public, anon;
grant execute on function public.undo_job_pick(bigint) to authenticated;

-- Same lock and same shape as set_dinner_job and set_dinner_job_person; returns the whole setting.
create function public.set_dinner_job_rotation(target_household uuid, mode text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  config jsonb;
begin
  if not public.is_household_planner(target_household) then
    raise exception 'only planners change dinner jobs' using errcode = '42501';
  end if;
  if mode is null or mode not in ('night', 'week') then
    raise exception 'not a way of taking turns Foon knows' using errcode = '22023';
  end if;

  select coalesce(settings -> 'dinner_jobs', '{}') into config from public.households where id = target_household for update;
  config := config || jsonb_build_object('rotation', mode);
  update public.households set settings = settings || jsonb_build_object('dinner_jobs', config)
  where id = target_household;
  return config;
end;
$$;

revoke execute on function public.set_dinner_job_rotation(uuid, text) from public, anon;
grant execute on function public.set_dinner_job_rotation(uuid, text) to authenticated;

-- A deleted profile's id comes out of the picks and the log, the way clear_member_notes does for notes (#406).
create function public.clear_member_job_picks(target uuid, in_household uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  named jsonb := to_jsonb(target::text);
begin
  perform set_config('foon.plan_change_source', 'job_erase', true);
  update public.plan_nights n
  set job_picks = coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(n.job_picks) e where e.value <> named), '{}')
  where n.household_id = in_household and n.job_picks <> '{}'
    and exists (select 1 from jsonb_each(n.job_picks) e where e.value = named);
  perform set_config('foon.plan_change_source', '', true);
  update public.plan_changes c
  set before_job_picks = coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(c.before_job_picks) e where e.value <> named), '{}')
  where c.household_id = in_household and c.before_job_picks is not null
    and exists (select 1 from jsonb_each(c.before_job_picks) e where e.value = named);
  update public.plan_changes c
  set after_job_picks = coalesce((select jsonb_object_agg(e.key, e.value) from jsonb_each(c.after_job_picks) e where e.value <> named), '{}')
  where c.household_id = in_household and c.after_job_picks is not null
    and exists (select 1 from jsonb_each(c.after_job_picks) e where e.value = named);
end;
$$;

revoke execute on function public.clear_member_job_picks(uuid, uuid) from public, anon, authenticated;

create function public.members_clear_job_picks_on_delete()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform public.clear_member_job_picks(old.id, old.household_id);
  return old;
end;
$$;

revoke execute on function public.members_clear_job_picks_on_delete() from public, anon, authenticated;

create trigger members_clear_job_picks_on_delete before delete on public.members
  for each row execute function public.members_clear_job_picks_on_delete();

-- As #417 left them (a move goes back through undo_move_dish), except that a job entry isn't the night moving either, and isn't a
-- pick to put back. Both look past it, the way they look past a note.
create or replace function public.undo_move_dish(target_change bigint)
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
               where c.night_id = night.id and c.id > entry.id and c.kind not in ('note', 'note_undo', 'job', 'job_undo'))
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
             where c.night_id = night.id and c.id > change.id and c.kind not in ('note', 'note_undo', 'job', 'job_undo'))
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
