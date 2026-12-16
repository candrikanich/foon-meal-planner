-- Freezer portions (#408). A stash item can say how many portions are left; "Use one" takes one off, and the last one marks it
-- used up. Planning a night from an item with several takes one portion into a row of its own. The table is written only
-- through functions, and another household can't read or write any of it.
begin;
select plan(34);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'alice@example.com', 'authenticated', 'authenticated'),
  ('b0000000-0000-0000-0000-00000000000b', 'bob@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');
-- Alice plans. Bob is a member. Carol plans another household.
insert into public.members (id, household_id, first_name, role, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Alice', 'planner',
   'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Bob', 'member',
   'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner',
   'c0000000-0000-0000-0000-00000000000c');
insert into public.meals (id, household_id, name, status) values
  ('00000000-0000-0000-0000-0000000002a1', '00000000-0000-0000-0000-0000000000a0', 'Chili', 'active'),
  ('00000000-0000-0000-0000-0000000002b1', '00000000-0000-0000-0000-0000000000b0', 'Paella', 'active');
insert into public.plans (id, household_id, week_start) values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-0000000000a0', '2037-11-01');
insert into public.plan_nights (id, household_id, plan_id, date) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1', '2037-11-02'),
  ('00000000-0000-0000-0000-0000000000d2', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1', '2037-11-03');

-- Adding -----------------------------------------------------------------------------------------
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select is((select portions from public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-01', 4)), 4, 'a member adds an item with 4 portions');
select is((select portions from public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-02')), null, 'a call without a count (an older app) records none: "some"');
select is((select portions from public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-03', null)), null, 'and so does a blank one');
select throws_ok($$ select public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-01', 0) $$, '22023', null, 'zero portions is not a count');
select throws_ok($$ select public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-01', 100) $$, '22023', null, 'nor is 100');
select throws_ok($$ select public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-01', -2) $$, '22023', null, 'or a negative');

-- Another household ---------------------------------------------------------------------------
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select is((select count(*)::int from public.freezer_stash), 0, 'another household reads none of it, portions included');
select throws_ok($$ select public.add_to_freezer('00000000-0000-0000-0000-0000000000a0',
  '00000000-0000-0000-0000-0000000002a1', '2026-01-01', 2) $$, '42501', null, 'or adds to it');
select throws_ok($$ select public.use_freezer_portion((select id from public.freezer_stash limit 1)) $$, 'P0002', null,
  'or uses a portion (it can''t even find one)');
select throws_ok($$ update public.freezer_stash set portions = 99 $$, '42501', null, 'direct writes to portions are refused');
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select throws_ok($$ update public.freezer_stash set portions = 99 $$, '42501', null, 'even for a planner');

-- Use one ------------------------------------------------------------------------------------
reset role;
insert into public.freezer_stash (id, household_id, meal_id, made_on, portions) values
  ('00000000-0000-0000-0000-0000000005a1', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000002a1', '2037-10-01', 3);
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select lives_ok($$ select public.use_freezer_portion('00000000-0000-0000-0000-0000000005a1') $$, 'a member uses one of 3');
select results_eq($$ select state, portions from public.freezer_stash where id = '00000000-0000-0000-0000-0000000005a1' $$,
  $$ values ('in', 2) $$, 'it''s still in the freezer with 2');
select public.use_freezer_portion('00000000-0000-0000-0000-0000000005a1');
select results_eq($$ select state, portions from public.freezer_stash where id = '00000000-0000-0000-0000-0000000005a1' $$,
  $$ values ('in', 1) $$, 'and then 1');
select public.use_freezer_portion('00000000-0000-0000-0000-0000000005a1');
select results_eq($$ select state, portions from public.freezer_stash where id = '00000000-0000-0000-0000-0000000005a1' $$,
  $$ values ('used', 1) $$, 'the last one marks it used up, and keeps its count');
select throws_ok($$ select public.use_freezer_portion('00000000-0000-0000-0000-0000000005a1') $$, 'FD002', null,
  'nothing more to use once it''s gone');
select lives_ok($$ select public.set_freezer_item('00000000-0000-0000-0000-0000000005a1', 'in') $$, 'Put back works');
select results_eq($$ select state, portions from public.freezer_stash where id = '00000000-0000-0000-0000-0000000005a1' $$,
  $$ values ('in', 1) $$, 'and returns the portion');
select lives_ok($$ select public.set_freezer_item('00000000-0000-0000-0000-0000000005a1', 'archived') $$, 'Toss still works');
select throws_ok($$ select public.use_freezer_portion('00000000-0000-0000-0000-0000000005a1') $$, 'FD002', null,
  'a tossed item can''t be used');

reset role;
insert into public.freezer_stash (id, household_id, meal_id, made_on) values
  ('00000000-0000-0000-0000-0000000005a2', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000002a1', '2037-10-01');
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.use_freezer_portion('00000000-0000-0000-0000-0000000005a2');
select results_eq($$ select state, portions from public.freezer_stash where id = '00000000-0000-0000-0000-0000000005a2' $$,
  $$ values ('used', null::integer) $$, 'an item with no count is used up whole');
select set_eq($$ select (portions between 1 and 99) from public.freezer_stash where portions is not null $$, $$ values (true) $$,
  'every recorded count is in range');

-- Planning a night from several portions -------------------------------------------------------
reset role;
insert into public.freezer_stash (id, household_id, meal_id, made_on, portions) values
  ('00000000-0000-0000-0000-0000000005a3', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000002a1', '2037-10-01', 3);
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select throws_ok($$ select public.use_freezer_item('00000000-0000-0000-0000-0000000000d1',
  '00000000-0000-0000-0000-0000000005a3', 'From the freezer') $$, '42501', null, 'a member still can''t plan a night from it');
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$ select public.use_freezer_item('00000000-0000-0000-0000-0000000000d1',
  '00000000-0000-0000-0000-0000000005a3', 'From the freezer, made Oct 1') $$, 'a planner plans a night from 3 portions');
select results_eq($$ select state, portions from public.freezer_stash where id = '00000000-0000-0000-0000-0000000005a3' $$,
  $$ values ('in', 2) $$, 'the item stays in the freezer with 2 left');
select is((select s.portions from public.plan_nights n join public.freezer_stash s on s.id = n.stash_item_id
  where n.id = '00000000-0000-0000-0000-0000000000d1'), 1, 'the night holds a one-portion row of its own');
select results_eq($$ select s.state, s.meal_id, s.made_on from public.plan_nights n join public.freezer_stash s on s.id = n.stash_item_id
  where n.id = '00000000-0000-0000-0000-0000000000d1' $$,
  $$ values ('used', '00000000-0000-0000-0000-0000000002a1'::uuid, '2037-10-01'::date) $$,
  'which is used, of the same dish and date');
select is((select count(*)::int from public.freezer_stash where meal_id = '00000000-0000-0000-0000-0000000002a1' and made_on = '2037-10-01'), 4,
  'nothing was deleted: 4 rows now, counting the two used up before');
select throws_ok($$ select public.use_freezer_portion((select stash_item_id from public.plan_nights where id = '00000000-0000-0000-0000-0000000000d1')) $$,
  'FD002', null, 'the portion on the night can''t be used again');

update public.plan_nights set meal_id = null, quick_pick = 'takeout', reason = null where id = '00000000-0000-0000-0000-0000000000d1';
select is((select count(*)::int from public.freezer_stash where state = 'in' and meal_id = '00000000-0000-0000-0000-0000000002a1'
  and made_on = '2037-10-01' and portions is not null), 2, 'changing the night puts the portion back in the freezer');
select is((select sum(portions)::int from public.freezer_stash where state = 'in' and made_on = '2037-10-01'), 3,
  'and all 3 portions are in the freezer again');

select lives_ok($$ select public.use_freezer_item('00000000-0000-0000-0000-0000000000d2',
  '00000000-0000-0000-0000-0000000005a3', 'From the freezer') $$, 'a planner plans another night from it');

-- Export -----------------------------------------------------------------------------------
select ok((public.export_household('00000000-0000-0000-0000-0000000000a0') -> 'freezer_stash') @> '[{"portions": 4}]',
  'the export carries portions');
select is((select relrowsecurity from pg_class where oid = 'public.freezer_stash'::regclass), true, 'row-level security is still on');

select * from finish();
rollback;
