-- When a tonight poll closes (#411): the starter picks, and the server holds the line no matter what the app sends. It closes no
-- sooner than ten minutes from now and no later than dinner; with dinner closer than that, or gone, ten minutes is what voting gets.
begin;
select plan(34);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.as_postgres() returns void language sql as $$
  select set_config('role', 'postgres', true);
$$;

insert into auth.users (id, email, aud, role) values
  ('b0000000-0000-0000-0000-00000000000b', 'bob@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');

-- A clock where it's about noon now, whenever the tests run, so dinner at 6pm is hours ahead.
update public.households
set settings = settings || jsonb_build_object('time_zone',
  (select case when k >= 0 then 'Etc/GMT+' || k else 'Etc/GMT-' || -k end
   from (select extract(hour from now() at time zone 'UTC')::int - 12 as k) offset_hours));

insert into public.members (id, household_id, first_name, role, guardian, age_group, user_id) values
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Bob', 'member', false, 'adult', 'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', true, 'adult',
   'c0000000-0000-0000-0000-00000000000c');
insert into public.plans (id, household_id, week_start) values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-0000000000a0', public.household_today('00000000-0000-0000-0000-0000000000a0'));
insert into public.plan_nights (id, household_id, plan_id, date, dinner_time) values
  ('00000000-0000-0000-0000-0000000004a1', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1', public.household_today('00000000-0000-0000-0000-0000000000a0'), '18:00');
select set_config('test.dinner', public.night_dinner_at('00000000-0000-0000-0000-0000000004a1')::text, true);

select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');

-- Too soon, too late, or not one thing.
select throws_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 5, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'FD021', null, 'five minutes is too soon');
select throws_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', now() + interval '9 minutes') $$, 'FD021', null,
  'so is a time nine minutes out');
select throws_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', -5, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'FD021', null, 'and so is a negative number');
select throws_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, '22023', null, 'it needs minutes or a time');
select throws_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 30, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', now() + interval '30 minutes') $$, '22023', null,
  'not both');

-- Too late isn't refused, it's capped at dinner: an older build sends minutes without knowing when dinner is.
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 600, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'ten hours starts a poll');
select is((select closes_at from public.polls where closes_at > clock_timestamp()), current_setting('test.dinner')::timestamptz, 'that closes at dinner');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', current_setting('test.dinner')::timestamptz + interval '1 hour') $$, 'as does a time an hour after dinner');
select is((select closes_at from public.polls where closes_at > clock_timestamp()), current_setting('test.dinner')::timestamptz, 'closing at dinner');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

-- Inside the bounds, each one closes when it was asked to.
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', now() + interval '11 minutes') $$, 'a time 11 minutes out');
select is((select closes_at from public.polls where closes_at > clock_timestamp()), now() + interval '11 minutes', 'closes at that time');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', current_setting('test.dinner')::timestamptz) $$,
  'a time right at dinner');
select is((select closes_at from public.polls where closes_at > clock_timestamp()), current_setting('test.dinner')::timestamptz,
  'closes at dinner');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 120, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'two hours, with dinner hours off');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 30, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'half an hour, today''s default');
select ok((select closes_at from public.polls where closes_at > clock_timestamp())
          between clock_timestamp() + interval '29 minutes' and clock_timestamp() + interval '31 minutes', 'closes in about 30 minutes');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

-- With dinner 20 minutes off, an older build's 30 minutes closes at dinner.
select pg_temp.as_postgres();
update public.plan_nights set dinner_time = ((now() at time zone public.household_time_zone('00000000-0000-0000-0000-0000000000a0')) + interval '20 minutes')::time
where id = '00000000-0000-0000-0000-0000000004a1';
select set_config('test.dinner2', public.night_dinner_at('00000000-0000-0000-0000-0000000004a1')::text, true);
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 30, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, '30 minutes with dinner 20 minutes away');
select is((select closes_at from public.polls where closes_at > clock_timestamp()), current_setting('test.dinner2')::timestamptz, 'closes at dinner');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

-- With dinner gone, ten minutes is what voting gets, however long was asked for; the app's rounded earliest time too.
select pg_temp.as_postgres();
update public.plan_nights set dinner_time = ((now() at time zone public.household_time_zone('00000000-0000-0000-0000-0000000000a0')) - interval '1 hour')::time
where id = '00000000-0000-0000-0000-0000000004a1';
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 15, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'past dinner, 15 minutes starts a poll');
select ok((select closes_at from public.polls where closes_at > clock_timestamp())
          between clock_timestamp() + interval '9 minutes 50 seconds' and clock_timestamp() + interval '10 minutes', 'that closes 10 minutes out');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', now() + interval '10 minutes 30 seconds') $$, 'so does a time 10.5 minutes out');
select ok((select closes_at from public.polls where closes_at > clock_timestamp())
          between clock_timestamp() + interval '9 minutes 50 seconds' and clock_timestamp() + interval '10 minutes', 'capped at 10 minutes out');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');
select lives_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', 10, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]') $$, 'and ten minutes is fine');
select lives_ok($$ select public.close_poll((select id from public.polls where closes_at > clock_timestamp())) $$, 'ended early');

-- Another household can't start one on this night, whatever time it asks for.
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select throws_ok($$ select public.start_tonight_poll('00000000-0000-0000-0000-0000000004a1', null, '[{"quick_pick":"takeout"},{"quick_pick":"leftovers"}]', now() + interval '30 minutes') $$, 'P0002', null,
  'another household can''t');

select * from finish();
rollback;
