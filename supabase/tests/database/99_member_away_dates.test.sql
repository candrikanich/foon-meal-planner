-- Away dates per person (#404): a stretch for one person puts them out of those nights; hand answers stay; only the right
-- people may set them; another household can't read or write them.
begin;
select plan(53);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.as_postgres() returns void language sql as $$
  select set_config('role', 'postgres', true);
$$;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'alice@example.com', 'authenticated', 'authenticated'),
  ('b0000000-0000-0000-0000-00000000000b', 'bob@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated'),
  ('d0000000-0000-0000-0000-00000000000d', 'cara@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');
-- Alice owns and plans. Bob is an adult member. Cara is a parent who doesn't plan. Owen is a kid. Sam was removed.
insert into public.members (id, household_id, first_name, role, guardian, user_id, status, age_group) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Alice', 'planner', true, 'a0000000-0000-0000-0000-00000000000a', 'active', 'adult'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Bob', 'member', false, 'b0000000-0000-0000-0000-00000000000b', 'active', 'adult'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a0', 'Owen', 'member', false, null, 'active', 'kid'),
  ('00000000-0000-0000-0000-0000000000a4', '00000000-0000-0000-0000-0000000000a0', 'Sam', 'member', false, null, 'removed', 'kid'),
  ('00000000-0000-0000-0000-0000000000a5', '00000000-0000-0000-0000-0000000000a0', 'Cara', 'member', true, 'd0000000-0000-0000-0000-00000000000d', 'active', 'adult'),
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', true, 'c0000000-0000-0000-0000-00000000000c', 'active', 'adult');

create function pg_temp.today() returns date language sql as $$ select public.household_today('00000000-0000-0000-0000-0000000000a0'); $$;

-- A week of nights starting tomorrow, everyone home.
insert into public.plans (id, household_id, week_start) values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-0000000000a0', pg_temp.today() + 1);
insert into public.plan_nights (id, household_id, plan_id, date)
select ('00000000-0000-0000-0000-0000000004a' || d)::uuid, '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1', pg_temp.today() + d
from generate_series(1, 7) as d;
insert into public.night_attendance (household_id, plan_night_id, member_id, expected)
select '00000000-0000-0000-0000-0000000000a0', n.id, m.id, true
from public.plan_nights n cross join public.members m
where n.household_id = '00000000-0000-0000-0000-0000000000a0' and m.household_id = '00000000-0000-0000-0000-0000000000a0' and m.status <> 'removed';

create function pg_temp.out_on(who text, day int) returns boolean language sql as $$
  select not a.expected from public.night_attendance a
  join public.plan_nights n on n.id = a.plan_night_id
  join public.members m on m.id = a.member_id
  where m.first_name = who and n.household_id = '00000000-0000-0000-0000-0000000000a0' and n.date = pg_temp.today() + day;
$$;
create function pg_temp.outs(who text) returns int[] language sql as $$
  select coalesce(array_agg(d order by d), '{}') from generate_series(1, 7) d where pg_temp.out_on(who, d);
$$;
create function pg_temp.stretch_count() returns bigint language sql as $$ select count(*) from public.member_away_dates; $$;

-- Owen is away nights 2 to 3 (a planner sets it) -------------------------------------------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');

select lives_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 2, pg_temp.today() + 3) $$,
  'a planner sets away dates for a kid');
select is(pg_temp.outs('Owen'), array[2, 3], 'those nights read as out for Owen');
select is(pg_temp.outs('Alice'), '{}'::int[], 'and nobody else');
select is((select count(*) from public.night_attendance where hand_marked), 0::bigint, 'Foon''s own write isn''t a hand answer');

-- A hand answer stays -----------------------------------------------------------------------------------------------------
-- Alice says Owen is home night 5 anyway, then away dates cover it.
select lives_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 5, pg_temp.today() + 6) $$,
  'a stretch over more nights');
select is(pg_temp.outs('Owen'), array[2, 3, 5, 6], 'nights 5 and 6 are out');
update public.night_attendance set expected = true
where member_id = '00000000-0000-0000-0000-0000000000a3'
  and plan_night_id in (select id from public.plan_nights where household_id = '00000000-0000-0000-0000-0000000000a0' and date = pg_temp.today() + 5);
select is(pg_temp.outs('Owen'), array[2, 3, 6], 'a planner can still say Owen is home on an away night');
select lives_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 4, pg_temp.today() + 7) $$,
  'an overlapping stretch');
select is(pg_temp.outs('Owen'), array[2, 3, 4, 6, 7], 'the hand answer on night 5 stays; the rest of the stretch applies');

-- Someone who says they're out by hand stays out when the dates go.
update public.night_attendance set expected = false
where member_id = '00000000-0000-0000-0000-0000000000a1'
  and plan_night_id in (select id from public.plan_nights where household_id = '00000000-0000-0000-0000-0000000000a0' and date = pg_temp.today() + 2);
select lives_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a1', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  'a planner sets their own');
select is(pg_temp.outs('Alice'), array[1, 2], 'Alice is out nights 1 and 2');

-- Taking a stretch away -----------------------------------------------------------------------------------------------------
select lives_ok($$ select public.remove_member_away(
  (select id from public.member_away_dates where first_night = pg_temp.today() + 2 and member_id = '00000000-0000-0000-0000-0000000000a3')) $$,
  'a planner removes a stretch');
select is(pg_temp.outs('Owen'), array[4, 6, 7], 'its nights go back, and the overlapping stretch still holds nights 4 to 7');
select is(pg_temp.outs('Alice'), array[1, 2], 'Alice''s stay');
select lives_ok($$ select public.remove_member_away(
  (select id from public.member_away_dates where first_night = pg_temp.today() + 5)) $$,
  'removing a stretch another one overlaps');
select is(pg_temp.outs('Owen'), array[4, 6, 7], 'leaves the nights the other still covers');
select lives_ok($$ select public.remove_member_away(
  (select id from public.member_away_dates where first_night = pg_temp.today() + 4)) $$,
  'removing the last one');
select is(pg_temp.outs('Owen'), '{}'::int[], 'Owen is home again, and the hand answer on night 5 was home too');

-- Nothing writes the table directly ---------------------------------------------------------------------------------------
select throws_ok($$ insert into public.member_away_dates (household_id, member_id, first_night, last_night)
  values ('00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000000a3', current_date, current_date) $$,
  '42501', null, 'no direct inserts');
select throws_ok($$ update public.member_away_dates set last_night = last_night + 1 $$, '42501', null, 'no direct updates');
select throws_ok($$ delete from public.member_away_dates $$, '42501', null, 'no direct deletes');

-- Validation --------------------------------------------------------------------------------------------------------------
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 3, pg_temp.today() + 2) $$,
  '22023', null, 'the last night can''t come before the first');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() - 3, pg_temp.today() - 2) $$,
  '22023', null, 'stretches already over are refused');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today(), pg_temp.today() + 400) $$,
  '22023', null, 'a year at most');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', null, pg_temp.today() + 4) $$,
  '22023', null, 'both dates are needed');

-- Who may ------------------------------------------------------------------------------------------------------------------
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a2', pg_temp.today() + 6, pg_temp.today() + 7) $$,
  'an adult sets their own');
select is(pg_temp.outs('Bob'), array[6, 7], 'Bob is out those nights');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  '42501', null, 'an adult who isn''t a parent can''t set a kid''s');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a1', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  '42501', null, 'or another adult''s');
select is((select count(*) from public.member_away_dates), 2::bigint, 'everyone in the household can read them (Bob sees Alice''s too)');

select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select lives_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  'a parent sets a kid''s');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a2', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  '42501', null, 'but not another adult''s');
select throws_ok($$ select public.remove_member_away((select id from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a2')) $$,
  '42501', null, 'or remove it');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a4', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  '42501', null, 'nobody sets dates for someone who was removed');

select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select throws_ok($$ select public.remove_member_away((select id from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a3')) $$,
  '42501', null, 'Bob can''t remove a kid''s');
select lives_ok($$ select public.remove_member_away((select id from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a2')) $$,
  'he can remove his own');

-- Another household ---------------------------------------------------------------------------------------------------------
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select is((select count(*) from public.member_away_dates), 0::bigint, 'another household reads nothing');
select throws_ok($$ select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 1, pg_temp.today() + 2) $$,
  '42501', null, 'another household''s planner can''t add');
select throws_ok($$ select public.remove_member_away((select id from public.member_away_dates limit 1)) $$,
  'P0002', null, 'or remove: it isn''t there as far as they can tell');

-- The household's own dates win; their removal restores through the person's stretches --------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.add_away_dates('00000000-0000-0000-0000-0000000000a0', pg_temp.today() + 3, pg_temp.today() + 4);
select is(pg_temp.outs('Owen'), array[1, 2, 3, 4], 'the household away takes nights 3 and 4 as well');
select public.remove_away_dates('00000000-0000-0000-0000-0000000000a0', pg_temp.today() + 3, pg_temp.today() + 4);
select is(pg_temp.outs('Owen'), array[1, 2], 'taking the household''s dates off leaves Owen''s own stretch');
select is((select count(*) from public.night_attendance where hand_marked), 2::bigint,
  'the household''s dates going on and off mark nothing as a hand answer (only Alice''s and Owen''s own edits above)');

-- Household dates over nights a person's stretch already covers, then the stretch goes: those nights come back home.
select public.add_away_dates('00000000-0000-0000-0000-0000000000a0', pg_temp.today() + 1, pg_temp.today() + 2);
select public.remove_away_dates('00000000-0000-0000-0000-0000000000a0', pg_temp.today() + 1, pg_temp.today() + 2);
select is(pg_temp.outs('Owen'), array[1, 2], 'after the household dates come off, Owen''s own stretch still holds');
select public.remove_member_away((select id from public.member_away_dates
  where member_id = '00000000-0000-0000-0000-0000000000a3' and first_night = pg_temp.today() + 1));
select is(pg_temp.outs('Owen'), '{}'::int[], 'and removing it brings those nights back to home: nothing was hand-marked on the way');
select is((select count(*) from public.night_attendance where hand_marked), 2::bigint, 'still only the two hand edits');

-- A new week follows the stretches --------------------------------------------------------------------------------------------
select pg_temp.as_postgres();
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.add_member_away('00000000-0000-0000-0000-0000000000a3', pg_temp.today() + 14, pg_temp.today() + 15);
select is(public.member_usually_home((select m from public.members m where id = '00000000-0000-0000-0000-0000000000a3'), pg_temp.today() + 14),
  false, 'member_usually_home says out on those nights');
select is(public.member_usually_home((select m from public.members m where id = '00000000-0000-0000-0000-0000000000a3'), pg_temp.today() + 16),
  true, 'and home the night after');

-- Removing a member keeps the history; their stretches stop applying ---------------------------------------------------------
select pg_temp.as_postgres();
update public.members set status = 'removed' where id = '00000000-0000-0000-0000-0000000000a3';
select ok((select count(*) from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a3') > 0,
  'their stretches are kept');
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select throws_ok($$ select public.remove_member_away((select id from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a3' limit 1)) $$,
  '42501', null, 'but nobody changes them any more');

-- Anonymizing someone takes their stretches, as it takes their usual schedule ----------------------------------------------------
select pg_temp.as_postgres();
insert into public.member_away_dates (household_id, member_id, first_night, last_night) values
  ('00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000000a5', pg_temp.today() + 1, pg_temp.today() + 2);
select is((select count(*) from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a5'), 1::bigint, 'Cara has one');
update public.members set anonymized_at = now() where id = '00000000-0000-0000-0000-0000000000a5';
select is((select count(*) from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a5'), 0::bigint,
  'anonymizing her deletes it');
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');

-- The data export carries them; erasing the member takes them -------------------------------------------------------------------
select ok(jsonb_array_length(public.export_household('00000000-0000-0000-0000-0000000000a0') -> 'member_away_dates') > 0, 'the export includes them');
select pg_temp.as_postgres();
delete from public.night_attendance where member_id = '00000000-0000-0000-0000-0000000000a3';
delete from public.members where id = '00000000-0000-0000-0000-0000000000a3';
select is((select count(*) from public.member_away_dates where member_id = '00000000-0000-0000-0000-0000000000a3'), 0::bigint,
  'deleting the member deletes their stretches');

select * from finish();
rollback;
