-- Away dates per person (#404). The household's own away dates (households.settings.away_dates) cover everyone; these
-- cover one person: a parent's work trip, a kid's camp. Both ends are nights, both included.
--
-- 1. member_away_dates holds the stretches. They're written only through add_member_away and remove_member_away, which
--    check who may (a planner for anyone; an adult for themselves; a parent for their kids), so the table has no write
--    grants. They're read by anyone in the household, like the household's own dates. Removing a member keeps their
--    stretches (history); member_usually_home and everything built on it skip removed members, so they stop applying.
--    A member's rows go with the member when the member row itself is deleted (delete a kid, erase the household), and when
--    they're anonymized, as their usual schedule does.
-- 2. A person away is out for those nights through night_attendance.expected, the same place a usual schedule and the
--    household's dates put them, so the day card, the check-in, allergy checks, Build my week and the dislike rule all
--    follow without being taught anything new. member_usually_home is the one place that answers it, so create_week
--    and the household dates' restore pick the stretches up too.
-- 3. A night someone already answered by hand keeps the answer. night_attendance.hand_marked says so: any write to
--    expected is a hand answer (a planner's edit, the check-in, "Wasn't home") unless the writer says it's Foon's own
--    (foon.attendance_source = 'away', as write_away_dates does). Foon's own writes recompute from the rules and
--    leave hand answers alone. Rows from before this migration are marked when they differ from what the rules say
--    or were answered at a check-in.

create table public.member_away_dates (
  id uuid primary key default gen_random_uuid(),
  household_id uuid not null references public.households (id),
  member_id uuid not null,
  first_night date not null,
  last_night date not null,
  created_at timestamptz not null default now(),
  foreign key (member_id, household_id) references public.members (id, household_id) on delete cascade,
  constraint member_away_dates_forward check (
    isfinite(first_night) and isfinite(last_night) and last_night >= first_night and last_night <= first_night + 366)
);

create index member_away_dates_member_idx on public.member_away_dates (member_id);
create index member_away_dates_household_idx on public.member_away_dates (household_id);

revoke all on public.member_away_dates from anon, authenticated;
grant select on public.member_away_dates to authenticated;

alter table public.member_away_dates enable row level security;

create policy "members read away dates" on public.member_away_dates
  for select to authenticated using (public.is_household_member(household_id));

-- Hand answers ----------------------------------------------------------------------------------------------------------

alter table public.night_attendance add column hand_marked boolean not null default false;

update public.night_attendance a
set hand_marked = true
from public.plan_nights n, public.members m
where n.id = a.plan_night_id and m.id = a.member_id
  and (a.checked_in_at is not null
       or a.expected is distinct from (public.member_usually_home(m, n.date)
                                       and not public.household_away_on(n.household_id, n.date)));

create function public.night_attendance_mark_hand()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if coalesce(current_setting('foon.attendance_source', true), '') <> 'away' then
    new.hand_marked := true;
  end if;
  return new;
end;
$$;

revoke execute on function public.night_attendance_mark_hand() from public, anon, authenticated;

create trigger night_attendance_mark_hand before update of expected on public.night_attendance
  for each row execute function public.night_attendance_mark_hand();

-- The household's own dates write expected for Foon, not for anyone.
create or replace function public.write_away_dates(target_household uuid, before jsonb, dates jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  today date := public.household_today(target_household);
  newly_away uuid[];
begin
  -- Set before anything below writes attendance, directly or through the triggers on plan_nights.
  perform set_config('foon.attendance_source', 'away', true);
  update public.households
  set settings = settings || jsonb_build_object('away_dates', dates)
  where id = target_household;

  select coalesce(array_agg(n.id), '{}') into newly_away
  from public.plan_nights n
  where n.household_id = target_household and n.date >= today
    and public.away_dates_cover(dates, n.date) and not public.away_dates_cover(before, n.date)
    and not exists (select 1 from public.meal_logs l where l.night_id = n.id)
    -- Tonight's dinner may already be eaten; a planner who's leaving before it swaps it off.
    and not (n.date = today and (n.meal_id is not null or n.quick_pick is not null));

  update public.requests set status = 'open', planned_night_id = null where planned_night_id = any (newly_away);
  -- The log says Foon cleared these, not whoever changed the dates.
  perform set_config('foon.plan_change_source', 'away', true);
  update public.plan_nights set meal_id = null, quick_pick = null, reason = null, locked = false
  where id = any (newly_away);
  perform set_config('foon.plan_change_source', '', true);
  update public.night_attendance set expected = false where plan_night_id = any (newly_away);
  -- The family's away, so nobody's cooking: the promise ends here, and shortening the dates doesn't bring it back.
  update public.night_claims set released_at = now() where night_id = any (newly_away) and released_at is null;

  -- A night still holding a dinner was never cleared, so whoever's home for it stands.
  update public.night_attendance a
  set expected = public.member_usually_home(m, n.date)
  from public.plan_nights n, public.members m
  where n.id = a.plan_night_id and m.id = a.member_id and m.status <> 'removed'
    and n.household_id = target_household and n.date >= today
    and n.meal_id is null and n.quick_pick is null
    and public.away_dates_cover(before, n.date) and not public.away_dates_cover(dates, n.date)
    and not exists (select 1 from public.meal_logs l where l.night_id = n.id);

  -- And tonight, swapped off while the dates covered it: it had no dinner to keep, so it ends the same way.
  update public.night_claims c set released_at = now()
  from public.plan_nights n
  where n.id = c.night_id and c.released_at is null
    and n.household_id = target_household and n.date >= today
    and n.meal_id is null and n.quick_pick is null
    and public.away_dates_cover(before, n.date) and not public.away_dates_cover(dates, n.date)
    and not exists (select 1 from public.meal_logs l where l.night_id = n.id);

  perform set_config('foon.attendance_source', '', true);
  return dates;
end;
$$;

create or replace function public.plan_nights_away_night_cleared()
returns trigger
language plpgsql set search_path = ''
as $$
declare
  previous text := coalesce(current_setting('foon.attendance_source', true), '');
begin
  if new.date >= public.household_today(new.household_id) and public.household_away_on(new.household_id, new.date) then
    perform set_config('foon.attendance_source', 'away', true);
    update public.night_attendance set expected = false where plan_night_id = new.id;
    -- Whoever called us may be mid-way through its own Foon-owned writes (write_away_dates).
    perform set_config('foon.attendance_source', previous, true);
  end if;
  return null;
end;
$$;

-- The rule -----------------------------------------------------------------------------------------------------------------

create or replace function public.member_usually_home(person public.members, day date)
returns boolean
language sql stable set search_path = ''
as $$
  select not (
    coalesce(person.attendance_defaults -> 'usually_away', '[]'::jsonb) @> to_jsonb(extract(isodow from day)::int)
    or public.away_pattern_covers(person.attendance_defaults -> 'away_pattern', day)
    or (person.status = 'away' and (person.away_until is null or day < person.away_until))
    or exists (select 1 from public.member_away_dates d
               where d.member_id = person.id and day between d.first_night and d.last_night)
  );
$$;

-- Brings the weeks already started into line with a person's stretches, for these nights from today on. Hand answers stay,
-- and so do nights the household's own dates cover (they have their own rules) and dinners already logged.
create function public.refresh_member_away_nights(target_member uuid, first_night date, last_night date)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  person public.members;
begin
  select * into person from public.members m where m.id = target_member and m.status <> 'removed';
  if person.id is null then
    return;
  end if;
  perform set_config('foon.attendance_source', 'away', true);
  update public.night_attendance a
  set expected = public.member_usually_home(person, n.date)
  from public.plan_nights n
  where n.id = a.plan_night_id and a.member_id = person.id
    and n.date between first_night and last_night
    and n.date >= public.household_today(person.household_id)
    and not a.hand_marked
    and a.expected is distinct from public.member_usually_home(person, n.date)
    and not public.household_away_on(person.household_id, n.date)
    and not exists (select 1 from public.meal_logs l where l.night_id = n.id);
  perform set_config('foon.attendance_source', '', true);
end;
$$;

revoke execute on function public.refresh_member_away_nights(uuid, date, date) from public, anon, authenticated;

-- A planner for anyone; an adult for themselves; a parent for their kids. Nobody for someone who's been removed.
create function public.may_set_member_away(target_member uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.members m
    where m.id = target_member and m.status <> 'removed' and public.session_is_active()
      and (public.is_household_planner(m.household_id)
           or (m.user_id = (select auth.uid()) and m.age_group = 'adult')
           or (m.age_group = 'kid' and public.is_household_manager(m.household_id)))
  );
$$;

revoke execute on function public.may_set_member_away(uuid) from public, anon;
grant execute on function public.may_set_member_away(uuid) to authenticated;

create function public.add_member_away(target_member uuid, first_night date, last_night date)
returns public.member_away_dates
language plpgsql security definer set search_path = ''
as $$
declare
  person public.members;
  saved public.member_away_dates;
begin
  if not public.may_set_member_away(target_member) then
    raise exception 'not yours to set' using errcode = '42501';
  end if;
  select * into person from public.members m where m.id = target_member for update;
  if first_night is null or last_night is null or not isfinite(first_night) or not isfinite(last_night)
     or last_night < first_night or last_night > first_night + 366
     or last_night < public.household_today(person.household_id) then
    raise exception 'away dates run forward from a first night to a last night, for a year at most, and aren''t over'
      using errcode = '22023';
  end if;
  if (select count(*) from public.member_away_dates d
      where d.member_id = person.id and d.last_night >= public.household_today(person.household_id)) >= 40 then
    raise exception 'too many away dates' using errcode = '22023';
  end if;

  insert into public.member_away_dates (household_id, member_id, first_night, last_night)
  values (person.household_id, person.id, first_night, last_night)
  returning * into saved;

  perform public.refresh_member_away_nights(person.id, first_night, last_night);
  return saved;
end;
$$;

revoke execute on function public.add_member_away(uuid, date, date) from public, anon;
grant execute on function public.add_member_away(uuid, date, date) to authenticated;

create function public.remove_member_away(target_stretch uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  stretch public.member_away_dates;
begin
  select * into stretch from public.member_away_dates d where d.id = target_stretch and public.is_household_member(d.household_id);
  if stretch.id is null then
    raise exception 'no away dates %', target_stretch using errcode = 'P0002';
  end if;
  if not public.may_set_member_away(stretch.member_id) then
    raise exception 'not yours to set' using errcode = '42501';
  end if;
  perform 1 from public.members m where m.id = stretch.member_id for update;

  delete from public.member_away_dates d where d.id = stretch.id;
  perform public.refresh_member_away_nights(stretch.member_id, stretch.first_night, stretch.last_night);
end;
$$;

revoke execute on function public.remove_member_away(uuid) from public, anon;
grant execute on function public.remove_member_away(uuid) to authenticated;

-- Anonymizing a member (a removed kid after 12 months, or an adult who deletes their account) clears their usual schedule, so it
-- clears their away dates too.
create function public.members_drop_away_dates()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.member_away_dates where member_id = new.id;
  return null;
end;
$$;

revoke execute on function public.members_drop_away_dates() from public, anon, authenticated;

create trigger members_drop_away_dates after update of anonymized_at on public.members
  for each row when (old.anonymized_at is null and new.anonymized_at is not null)
  execute function public.members_drop_away_dates();

-- Exporting ------------------------------------------------------------------------------------------------------------

-- As 20261130000000_forwarded_receipts, plus each person's away dates.
create or replace function public.export_household(target_household uuid)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
begin
  if not (public.is_household_planner(target_household) or public.is_household_manager(target_household)) then
    raise exception 'only planners and parents export the household' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'exported_at', now(),
    'household', (select to_jsonb(h) - 'owner' from public.households h where id = target_household),
    'members', (select coalesce(jsonb_agg(to_jsonb(m) - 'user_id' - 'household_id' order by m.created_at), '[]')
                from public.members m where household_id = target_household),
    'allergies', (select coalesce(jsonb_agg(to_jsonb(a) - 'household_id'), '[]')
                  from public.member_allergies a where household_id = target_household),
    'consents', (select coalesce(jsonb_agg(to_jsonb(c) - 'household_id' - 'granted_by' order by c.granted_at), '[]')
                 from public.consents c where household_id = target_household),
    'consent_agreements', (select coalesce(jsonb_agg(to_jsonb(a) - 'household_id' - 'agreed_by' order by a.agreed_at), '[]')
                           from public.consent_agreements a where household_id = target_household),
    'agreement_holds', (
      select coalesce(jsonb_agg(to_jsonb(h) order by h.held_at), '[]')
      from (select id, kind, member_id, consent_id, held_version, required_version, was_linked, held_at, released_at,
                   released_reason, relinked
            from public.agreement_holds where household_id = target_household) h),
    'parental_consent_requests', (
      select coalesce(jsonb_agg(to_jsonb(r) order by r.created_at), '[]')
      from (select id, member_id, status, reason, email_source, text_version, token_sent_at, expires_at, decided_at,
                   confirmed_at, ended_at, created_at
            from public.parental_consent_requests where household_id = target_household) r),
    'meals', (select coalesce(jsonb_agg(to_jsonb(m) - 'household_id' order by m.name), '[]')
              from public.meals m where household_id = target_household),
    'meal_ingredients', (select coalesce(jsonb_agg(to_jsonb(i) - 'household_id'), '[]')
                         from public.meal_ingredients i where household_id = target_household),
    'meal_sides', (select coalesce(jsonb_agg(to_jsonb(s) - 'household_id'), '[]')
                   from public.meal_sides s where household_id = target_household),
    'items', (select coalesce(jsonb_agg(to_jsonb(i) - 'household_id' order by i.canonical_name), '[]')
              from public.items i where household_id = target_household),
    'traditions', (select coalesce(jsonb_agg(to_jsonb(t) - 'household_id'), '[]')
                   from public.traditions t where household_id = target_household),
    'plans', (select coalesce(jsonb_agg(to_jsonb(p) - 'household_id' order by p.week_start), '[]')
              from public.plans p where household_id = target_household),
    'nights', (select coalesce(jsonb_agg(to_jsonb(n) - 'household_id' order by n.date), '[]')
               from public.plan_nights n where household_id = target_household),
    'attendance', (select coalesce(jsonb_agg(to_jsonb(a) - 'household_id'), '[]')
                   from public.night_attendance a where household_id = target_household),
    'list_items', (select coalesce(jsonb_agg(to_jsonb(l) - 'household_id'), '[]')
                   from public.list_items l where household_id = target_household),
    'meal_logs', (select coalesce(jsonb_agg(to_jsonb(l) - 'household_id' order by l.created_at), '[]')
                  from public.meal_logs l where household_id = target_household),
    'reactions', (select coalesce(jsonb_agg(to_jsonb(r) - 'household_id' order by r.created_at), '[]')
                  from public.reactions r where household_id = target_household),
    'hidden_comments', (select coalesce(jsonb_agg(to_jsonb(c) - 'household_id' order by c.hidden_at), '[]')
                        from public.hidden_comments c where household_id = target_household),
    'chef_thanks', (select coalesce(jsonb_agg(to_jsonb(t) - 'household_id' order by t.created_at), '[]')
                    from public.chef_thanks t where household_id = target_household),
    'serving_notes', (select coalesce(jsonb_agg(to_jsonb(n) - 'household_id' order by n.created_at), '[]')
                      from public.serving_notes n where household_id = target_household),
    'requests', (select coalesce(jsonb_agg(to_jsonb(r) - 'household_id' order by r.created_at), '[]')
                 from public.requests r where household_id = target_household),
    'request_plus_ones', (select coalesce(jsonb_agg(to_jsonb(p) - 'household_id' order by p.created_at), '[]')
                          from public.request_plus_ones p where household_id = target_household),
    'attendance_templates', (select coalesce(jsonb_agg(to_jsonb(t) - 'household_id' order by t.created_at), '[]')
                             from public.attendance_templates t where household_id = target_household),
    'member_away_dates', (select coalesce(jsonb_agg(to_jsonb(d) - 'household_id' order by d.first_night, d.created_at), '[]')
                          from public.member_away_dates d where household_id = target_household),
    'freezer_stash', (select coalesce(jsonb_agg(to_jsonb(f) - 'household_id' order by f.created_at), '[]')
                      from public.freezer_stash f where household_id = target_household),
    'night_claims', (select coalesce(jsonb_agg(to_jsonb(c) - 'household_id' order by c.created_at), '[]')
                     from public.night_claims c where household_id = target_household),
    'plan_changes', (select coalesce(jsonb_agg(to_jsonb(c) - 'household_id' order by c.id), '[]')
                     from public.plan_changes c where household_id = target_household),
    'notification_log', (select coalesce(jsonb_agg(to_jsonb(l) - 'household_id' order by l.created_at), '[]')
                         from public.notification_log l where household_id = target_household),
    'polls', (select coalesce(jsonb_agg(to_jsonb(p) - 'household_id' order by p.created_at), '[]')
              from public.polls p where household_id = target_household),
    'poll_votes', (select coalesce(jsonb_agg(to_jsonb(v) - 'household_id' order by v.voted_at), '[]')
                   from public.poll_votes v where household_id = target_household),
    'receipt_aliases', (select coalesce(jsonb_agg(to_jsonb(r) - 'household_id' order by r.raw_text), '[]')
                        from public.receipt_aliases r where household_id = target_household),
    'ai_jobs', (select coalesce(jsonb_agg(to_jsonb(j) - 'household_id' order by j.created_at), '[]')
                from public.ai_jobs j where household_id = target_household),
    'shopping_trips', (select coalesce(jsonb_agg(to_jsonb(t) - 'household_id' order by t.finished_at), '[]')
                       from public.shopping_trips t where household_id = target_household),
    'forwarded_receipts', (select coalesce(jsonb_agg(jsonb_build_object('id', f.id, 'lines', f.lines,
                                                                        'received_at', f.received_at)
                                                     order by f.received_at), '[]')
                           from public.forwarded_receipts f where f.household_id = target_household),
    'receipt_senders', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'member_id', s.member_id,
                                                                     'address_hint', s.address_hint,
                                                                     'confirmed_at', s.confirmed_at,
                                                                     'created_at', s.created_at)
                                                  order by s.created_at), '[]')
                        from public.receipt_senders s where s.household_id = target_household)
  );
end;
$$;
