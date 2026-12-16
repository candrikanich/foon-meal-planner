-- Couldn't find it: the shopper tells the family (#405). After "Let the family know" is saved, the planners at home hear
-- "Ben couldn't find something." / "Tap to see the list.", never the item and never the note (Chris, 2026-12-15, keeping the
-- 2026-11-02 rule that a push may name a person but never a dish). The item and the note are on the quick list.
-- 1. New kind 'couldnt_find' on push_outbox and notification_log, ranked with won't-be-home and will-cook (after a store run,
--    before the poll); it counts toward the weekly budget like they do. claim_push_outbox needs no change: its stale rule
--    reads expires_at, and push_outbox_stands lets every other kind stand.
-- 2. tell_family_couldnt_find(target_household, tapped_at): security definer, for a member of the household who hasn't been
--    removed. It is called through the offline queue, so a tap made in a store with no signal arrives when the phone
--    reconnects; the phone's tap time is kept to now at the latest, and one older than 2 hours sends nothing, so a trip
--    from yesterday never pushes this morning. A push is good for 2 hours from the tap.
-- 3. Who: the household's planners (not removed) with a device, other than the shopper, on Balanced or Engaged (the rule
--    won't-be-home and will-cook use), home today (not travelling, not on an away stretch, not marked away tonight), not on
--    an away day. Each by their own quiet hours; one they'd hold past the 2 hours isn't queued.
-- 4. One per shopper per planner per 30 minutes (a trip), counting one still waiting, so several items in one trip, or a
--    resend of a queued change, don't pile up. The shopper is locked while it runs, so two taps at once line up.
-- 5. Named by first name; a kid whose parental consent is withdrawn isn't (push_name_args), and the push says "Someone".

alter table public.notification_log drop constraint notification_log_type_check;
alter table public.notification_log add constraint notification_log_type_check check (type in (
  'time_to_plan', 'prep_reminder', 'after_dinner', 'day_of_check_in', 'requests_open', 'plan_set', 'no_plan_tonight',
  'tonight_poll', 'urgent_item', 'new_requests', 'weekly_recap', 'claim', 'request_planned', 'heading_to_store',
  'not_home', 'rating_roundup', 'agreement_hold', 'couldnt_find'));

alter table public.push_outbox drop constraint push_outbox_kind_check;
alter table public.push_outbox add constraint push_outbox_kind_check check (kind in (
  'time_to_plan', 'prep_reminder', 'after_dinner', 'day_of_check_in', 'requests_open', 'plan_set', 'no_plan_tonight',
  'tonight_poll', 'urgent_item', 'new_requests', 'weekly_recap', 'claim', 'request_planned', 'heading_to_store',
  'not_home', 'rating_roundup', 'agreement_hold', 'couldnt_find'));

-- As agreements', plus couldn't find it ranked with won't-be-home and will-cook.
create or replace function public.push_kind_rank(row_kind text)
returns int
language sql immutable set search_path = ''
as $$
  select case row_kind
    when 'plan_set' then 0 when 'urgent_item' then 0 when 'heading_to_store' then 0 when 'agreement_hold' then 0
    when 'not_home' then 1 when 'claim' then 1 when 'couldnt_find' then 1
    when 'tonight_poll' then 2
    else 3
  end;
$$;

create function public.tell_family_couldnt_find(target_household uuid, tapped_at timestamptz)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  tz text := public.household_time_zone(target_household);
  today date := (now() at time zone tz)::date;
  me public.members;
  tapped timestamptz := least(tapped_at, now());
  expires timestamptz := tapped + interval '2 hours';
  tonight uuid;
begin
  select * into me from public.members
  where id = public.my_member_id(target_household) and status <> 'removed';
  if me.id is null then
    raise exception 'not a member of this household' using errcode = '42501';
  end if;
  if expires <= now() or public.household_away_on(target_household, today) then
    return;
  end if;

  perform 1 from public.members where id = me.id for no key update;
  select n.id into tonight from public.plan_nights n where n.household_id = target_household and n.date = today limit 1;

  insert into public.push_outbox
    (household_id, member_id, kind, about_member_id, args, not_before, expires_at)
  select m.household_id, m.id, 'couldnt_find', me.id, public.push_name_args(me.id), held.not_before, expires
  from public.members m
  cross join lateral (select public.push_not_before(tz, m.age_group = 'kid', now()) as not_before) held
  where m.household_id = target_household and m.role = 'planner' and m.status <> 'removed' and m.id <> me.id
    and public.member_preset(m.id) <> 'light'
    and public.member_usually_home(m, today)
    and not exists (select 1 from public.night_attendance a
                    where a.plan_night_id = tonight and a.member_id = m.id and not a.expected)
    and held.not_before < expires
    and exists (select 1 from public.push_devices d where d.member_id = m.id)
    and not exists (select 1 from public.push_outbox o
                    where o.member_id = m.id and o.kind = 'couldnt_find' and o.about_member_id = me.id
                      and o.created_at > now() - interval '30 minutes');
end;
$$;

revoke execute on function public.tell_family_couldnt_find(uuid, timestamptz) from public, anon;
grant execute on function public.tell_family_couldnt_find(uuid, timestamptz) to authenticated;
