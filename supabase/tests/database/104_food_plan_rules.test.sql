-- Keep weeknights quick and meat-free nights (#410): both are entries in households.settings.food_rules, written only by
-- set_food_rule, planners of that household only, validated on the server. The skip rules still work, and another household
-- can neither write nor read any of it.
begin;
select plan(23);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.rules(household uuid) returns jsonb language sql as $$
  select settings -> 'food_rules' from public.households where id = household;
$$;
grant execute on function pg_temp.rules(uuid) to authenticated;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'alice@example.com', 'authenticated', 'authenticated'),
  ('b0000000-0000-0000-0000-00000000000b', 'bob@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');
insert into public.members (id, household_id, first_name, role, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Alice', 'planner', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Bob', 'member', 'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', 'c0000000-0000-0000-0000-00000000000c');

-- Who can write ----------------------------------------------------------------------------------
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '1,2') $$,
  '42501', null, 'a member can''t keep weeknights quick');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '2') $$,
  '42501', null, 'or ask for meat-free nights');
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '1,2') $$,
  '42501', null, 'another household''s planner can''t write them');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '2') $$,
  '42501', null, 'either');

-- Keep weeknights quick -----------------------------------------------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select is(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '4,1,3,2,2'),
  '[{"avoid": "quick_weeknights", "days": [1, 2, 3, 4]}]'::jsonb, 'a planner sets the days, sorted and without repeats');
select is(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '1,5'),
  '[{"avoid": "quick_weeknights", "days": [1, 5]}]'::jsonb, 'setting it again replaces it: one entry');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '0,1') $$,
  '22023', null, 'no weekday 0');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '8') $$,
  '22023', null, 'or 8');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', 'mon,tue') $$,
  '22023', null, 'or names');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', '') $$,
  '22023', null, 'or nothing at all (null turns it off)');

-- Meat-free nights ------------------------------------------------------------------------------------------
select is(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '2'),
  '[{"avoid": "quick_weeknights", "days": [1, 5]}, {"avoid": "meat_free_nights", "count": 2}]'::jsonb,
  'a count joins the list as it is on the server');
select is(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '7') -> 1 ->> 'count', '7',
  'up to seven');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '8') $$,
  '22023', null, 'no more');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '-1') $$,
  '22023', null, 'and no fewer');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '10') $$,
  '22023', null, 'two digits aren''t a count');

-- The skip rules still work beside them -----------------------------------------------------------------
select is(jsonb_array_length(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'pork', 'every_night')), 3,
  'a skip rule adds to the list');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'pork', 'advent') $$,
  '22023', null, 'and still only knows its nights');
select throws_ok($$ select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'kosher', '1') $$,
  '22023', null, 'and only the foods it can recognize');

-- Taking them away --------------------------------------------------------------------------------------
select is(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '0'),
  '[{"avoid": "quick_weeknights", "days": [1, 5]}, {"avoid": "pork", "when": "every_night"}]'::jsonb,
  'zero takes the count away');
select is(public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'quick_weeknights', null),
  '[{"avoid": "pork", "when": "every_night"}]'::jsonb, 'null takes the quick weeknights away, and leaves the rest');

-- Only set_food_rule writes them: a settings save, from any app, keeps them ---------------------------------------
select public.set_food_rule('00000000-0000-0000-0000-0000000000a0', 'meat_free_nights', '3');
select public.update_household_settings('00000000-0000-0000-0000-0000000000a0', '{"food_rules": [], "takeout_nights": 1}');
select is(pg_temp.rules('00000000-0000-0000-0000-0000000000a0') -> 1 ->> 'count', '3',
  'a settings save leaves the count alone');

-- Another household has none of it --------------------------------------------------------------------------
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select is(pg_temp.rules('00000000-0000-0000-0000-0000000000b0'), null, 'the Carters have no rules');
select is((select count(*)::int from public.households where id = '00000000-0000-0000-0000-0000000000a0'), 0,
  'and can''t read the Andersons'' household row, rules included');

select * from finish();
rollback;
