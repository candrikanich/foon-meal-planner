-- Couldn't find it, tell the family (#405): the planners at home hear that someone couldn't find something, by name and
-- never the item or the note, once per shopper per half hour, on Balanced and Engaged, within budgets; other families can't
-- trigger it, and a tap that's too old sends nothing.
begin;
select plan(33);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;

create function pg_temp.as_postgres() returns void language sql as $$
  select set_config('request.jwt.claims', '', true), set_config('role', 'postgres', true);
$$;

-- Households whose clock is at a given hour now, whenever the tests run.
create function pg_temp.clock_at(target_hour int) returns text language sql as $$
  select case when k >= 0 then 'Etc/GMT+' || k else 'Etc/GMT-' || -k end
  from (select case when raw > 12 then raw - 24 else raw end as k
        from (select (extract(hour from now() at time zone 'UTC')::int - target_hour + 24) % 24 as raw) wrapped) offset_hours;
$$;

create function pg_temp.heard(shopper uuid default null) returns table (first_name text) language sql as $$
  select m.first_name from public.push_outbox o join public.members m on m.id = o.member_id
  where o.kind = 'couldnt_find' and (shopper is null or o.about_member_id = shopper) order by m.first_name;
$$;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'alice@example.com', 'authenticated', 'authenticated'),
  ('b0000000-0000-0000-0000-00000000000b', 'bob@example.com', 'authenticated', 'authenticated'),
  ('e0000000-0000-0000-0000-00000000000e', 'kim@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated'),
  ('70000000-0000-0000-0000-000000000007', 'tom@example.com', 'authenticated', 'authenticated'),
  ('80000000-0000-0000-0000-000000000008', 'rex@example.com', 'authenticated', 'authenticated'),
  ('90000000-0000-0000-0000-000000000009', 'pam@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');

-- About 4pm now: after school on any day, before quiet hours, so everyone can hear at once.
update public.households set settings = settings || jsonb_build_object('time_zone', pg_temp.clock_at(16));

insert into public.members (id, household_id, first_name, role, guardian, age_group, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Alice', 'planner', true, 'adult', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Bob', 'member', false, 'adult', 'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a0', 'Kim', 'member', false, 'kid', 'e0000000-0000-0000-0000-00000000000e'),
  ('00000000-0000-0000-0000-0000000000a7', '00000000-0000-0000-0000-0000000000a0', 'Tom', 'planner', false, 'adult', '70000000-0000-0000-0000-000000000007'),
  ('00000000-0000-0000-0000-0000000000a8', '00000000-0000-0000-0000-0000000000a0', 'Rex', 'member', false, 'adult', '80000000-0000-0000-0000-000000000008'),
  ('00000000-0000-0000-0000-0000000000a9', '00000000-0000-0000-0000-0000000000a0', 'Pam', 'planner', false, 'adult', '90000000-0000-0000-0000-000000000009'),
  ('00000000-0000-0000-0000-0000000000aa', '00000000-0000-0000-0000-0000000000a0', 'Dee', 'planner', false, 'adult', null),
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', true, 'adult',
   'c0000000-0000-0000-0000-00000000000c');

select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.register_push_device(repeat('a1', 32), 'sandbox');
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.register_push_device(repeat('b2', 32), 'sandbox');
select pg_temp.as_user('70000000-0000-0000-0000-000000000007');
select public.register_push_device(repeat('a7', 32), 'sandbox');
select pg_temp.as_user('90000000-0000-0000-0000-000000000009');
select public.register_push_device(repeat('a9', 32), 'sandbox');
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select public.register_push_device(repeat('c1', 32), 'sandbox');
select pg_temp.as_postgres();
-- Tom is travelling (no return date); Rex was removed but still has his account; Dee has no device.
update public.members set status = 'away' where id = '00000000-0000-0000-0000-0000000000a7';
update public.members set status = 'removed' where id = '00000000-0000-0000-0000-0000000000a8';

-- Who can ask -----------------------------------------------------------------------------------------------------------------

select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select throws_ok($$ select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now()) $$, '42501', null,
  'someone from another family can''t trigger it');
select pg_temp.as_user('80000000-0000-0000-0000-000000000008');
select throws_ok($$ select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now()) $$, '42501', null,
  'nor someone removed from the family');
select pg_temp.as_postgres();
set local role anon;
select throws_ok($$ select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now()) $$, '42501', null, 'nor anyone signed out');
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox), 0::bigint, 'and none of that sent anything');

-- Who hears ------------------------------------------------------------------------------------------------------------------

select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$ select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now()) $$, 'any member, not just a planner, can tell the family');
select pg_temp.as_postgres();
select results_eq($$ select * from pg_temp.heard() $$, $$ values ('Alice'), ('Pam') $$,
  'the planners at home with a device hear: not the shopper, not Tom who is travelling, not Dee who has no device, not Rex, '
  'not another family');
select results_eq($$ select distinct kind, args, about_member_id, item_free from (
    select o.kind, o.args, o.about_member_id, o.night_id is null and o.plan_id is null as item_free, o.expires_at
    from public.push_outbox o) q $$,
  $$ values ('couldnt_find', '{"name": "Bob"}'::jsonb, '00000000-0000-0000-0000-0000000000a2'::uuid, true) $$,
  'Bob''s first name is all it carries: no item, no note');
select is((select count(*) from public.push_outbox where expires_at <= now() + interval '2 hours'
                                                        and expires_at > now() + interval '119 minutes'), 2::bigint,
  'each is good for two hours');
select is((select count(*) from public.push_outbox o join public.members m on m.id = o.member_id
           where o.not_before <> public.push_not_before(public.household_time_zone(o.household_id),
                                                       m.age_group = 'kid', o.created_at)), 0::bigint,
  'each by their own quiet hours');

-- Once a trip ------------------------------------------------------------------------------------------------------------------

select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox), 2::bigint, 'several items in one trip, or a resend, don''t pile up');
update public.push_outbox set sent_at = now() - interval '20 minutes';
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox), 2::bigint, 'one already sent twenty minutes ago holds it back too');
update public.push_outbox set created_at = now() - interval '31 minutes', sent_at = now() - interval '31 minutes';
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox where sent_at is null), 2::bigint, 'half an hour on, a new trip is news again');

delete from public.push_outbox;
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select results_eq($$ select * from pg_temp.heard() $$, $$ values ('Pam') $$,
  'a planner who goes shopping tells the other planners, never herself');
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox where about_member_id = '00000000-0000-0000-0000-0000000000a2'), 2::bigint,
  'the limit is per shopper: Bob''s trip still tells both');

delete from public.push_outbox;
select pg_temp.as_user('e0000000-0000-0000-0000-00000000000e');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select results_eq($$ select distinct args from public.push_outbox $$, $$ values ('{"name": "Kim"}'::jsonb) $$,
  'a kid shopper tells the planners too, by first name');

-- Presets, home, away -----------------------------------------------------------------------------------------------------------

delete from public.push_outbox;
update public.members set notification_prefs = '{"preset": "light"}' where id = '00000000-0000-0000-0000-0000000000a9';
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select results_eq($$ select * from pg_temp.heard() $$, $$ values ('Alice') $$, 'a planner on Light isn''t told');
update public.households set settings = settings || '{"notification_preset": "engaged"}';
update public.members set notification_prefs = '{"preset": "balanced"}' where id = '00000000-0000-0000-0000-0000000000a9';
delete from public.push_outbox;
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select results_eq($$ select * from pg_temp.heard() $$, $$ values ('Alice'), ('Pam') $$, 'Balanced and Engaged both are');
update public.members set notification_prefs = '{}' where id = '00000000-0000-0000-0000-0000000000a9';
update public.households set settings = settings - 'notification_preset';

delete from public.push_outbox;
update public.members
set attendance_defaults = jsonb_build_object('usually_away', jsonb_build_array(
  extract(isodow from public.household_today('00000000-0000-0000-0000-0000000000a0'))::int))
where id = '00000000-0000-0000-0000-0000000000a9';
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select results_eq($$ select * from pg_temp.heard() $$, $$ values ('Alice') $$, 'a planner who''s usually away today isn''t told');
update public.members set attendance_defaults = '{}' where id = '00000000-0000-0000-0000-0000000000a9';

delete from public.push_outbox;
insert into public.plans (id, household_id, week_start) values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-0000000000a0', public.household_today('00000000-0000-0000-0000-0000000000a0'));
insert into public.plan_nights (id, household_id, plan_id, date, dinner_time) values
  ('00000000-0000-0000-0000-0000000004a1', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1',
   public.household_today('00000000-0000-0000-0000-0000000000a0'), '23:00');
insert into public.night_attendance (household_id, plan_night_id, member_id, expected) values
  ('00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000004a1', '00000000-0000-0000-0000-0000000000a1', false);
delete from public.push_outbox;
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select results_eq($$ select * from pg_temp.heard() $$, $$ values ('Pam') $$, 'a planner who won''t be home tonight isn''t told');
delete from public.night_attendance;

delete from public.push_outbox;
update public.households
set settings = settings || jsonb_build_object('away_dates', jsonb_build_array(jsonb_build_object(
  'from', public.household_today('00000000-0000-0000-0000-0000000000a0'), 'to', public.household_today('00000000-0000-0000-0000-0000000000a0'))));
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$ select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now()) $$, 'on an away day it still saves');
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox), 0::bigint, 'and tells nobody');
update public.households set settings = settings - 'away_dates';

-- Offline: when the phone gets back ----------------------------------------------------------------------------------------------

select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now() - interval '3 hours');
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox), 0::bigint, 'a tap synced three hours late is old news and sends nothing');
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now() - interval '90 minutes');
select pg_temp.as_postgres();
select results_eq($$ select count(*)::int, count(*) filter (where expires_at between now() + interval '29 minutes'
                                                                              and now() + interval '31 minutes')::int
                     from public.push_outbox $$, $$ values (2, 2) $$,
  'one synced after 90 minutes is good for the 30 that''s left of its two hours');
delete from public.push_outbox;
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now() + interval '1 day');
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox where expires_at > now() + interval '121 minutes'), 0::bigint,
  'a phone clock running ahead can''t stretch it');

-- Sending ----------------------------------------------------------------------------------------------------------------------

select is(public.push_kind_rank('couldnt_find'), 1, 'it ranks with won''t-be-home and will-cook');
select ok(not public.push_outside_budget('couldnt_find'), 'and counts toward the weekly budget');
update public.push_outbox set not_before = now() - interval '1 minute';
set local role service_role;
select results_eq($$ select kind, args from public.claim_push_outbox(10) order by 1 limit 1 $$,
  $$ values ('couldnt_find', '{"name": "Bob"}'::jsonb) $$, 'send-push is handed the kind and the name');
select pg_temp.as_postgres();

delete from public.push_outbox;
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
insert into public.notification_log (id, household_id, member_id, type, channel, scheduled_for, sent_at)
select gen_random_uuid(), '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000000a1', 'prep_reminder', 'push', now(), now()
from generate_series(1, 15);
update public.push_outbox set not_before = now() - interval '1 minute';
set local role service_role;
select results_eq($$ select o.id from public.claim_push_outbox(10) o join public.push_outbox p on p.id = o.id
                     where p.member_id = '00000000-0000-0000-0000-0000000000a1' $$, $$ select null::uuid where false $$,
  'a planner whose week is full doesn''t get it');
select pg_temp.as_postgres();
select is((select failed from public.push_outbox where member_id = '00000000-0000-0000-0000-0000000000a1'), 'over_budget',
  'it''s dropped, not held for later');
update public.push_outbox set expires_at = now() - interval '1 second' where member_id = '00000000-0000-0000-0000-0000000000a9';
set local role service_role;
select is((select count(*) from public.claim_push_outbox(10)), 0::bigint, 'and one past its two hours isn''t sent');
select pg_temp.as_postgres();
select is((select failed from public.push_outbox where member_id = '00000000-0000-0000-0000-0000000000a9'), 'stale',
  'it''s given up');

-- Leaving, quiet hours -----------------------------------------------------------------------------------------------------------

delete from public.push_outbox;
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
update public.members set status = 'removed', user_id = null where id = '00000000-0000-0000-0000-0000000000a2';
select is((select count(*) from public.push_outbox where about_member_id = '00000000-0000-0000-0000-0000000000a2'), 0::bigint,
  'someone removed takes the pushes about them along');

update public.households set settings = settings || jsonb_build_object('time_zone', pg_temp.clock_at(22));
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.tell_family_couldnt_find('00000000-0000-0000-0000-0000000000a0', now());
select pg_temp.as_postgres();
select is((select count(*) from public.push_outbox), 0::bigint,
  'at 10pm quiet hours would hold it past its two hours, so nothing is queued');

select * from finish();
rollback;
