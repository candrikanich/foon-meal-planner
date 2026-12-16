-- Hand-picked dinner jobs and the rotation choice (#409). A planner hands a job to someone for one night through
-- set_dinner_job_pick; it's logged and a planner undoes the newest one; the rotation setting is written only by
-- set_dinner_job_rotation; a deleted profile's id leaves the picks. Another household can't read or write any of it.
begin;
select plan(49);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.picks(night uuid) returns jsonb language sql as $$
  select job_picks from public.plan_nights where id = night;
$$;
create function pg_temp.entries(night uuid) returns int language sql as $$
  select count(*)::int from public.plan_changes where night_id = night;
$$;
create function pg_temp.last_change(night uuid) returns public.plan_changes language sql as $$
  select * from public.plan_changes where night_id = night order by id desc limit 1;
$$;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'alice@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated'),
  ('e0000000-0000-0000-0000-00000000000e', 'dee@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');
-- Alice plans, Dee is a member, Kim is a kid with no account of her own, and Carol plans another household.
insert into public.members (id, household_id, first_name, role, age_group, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Alice', 'planner', 'adult', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a0', 'Dee', 'member', 'adult', 'e0000000-0000-0000-0000-00000000000e'),
  ('00000000-0000-0000-0000-0000000000a4', '00000000-0000-0000-0000-0000000000a0', 'Kim', 'member', 'kid', null),
  ('00000000-0000-0000-0000-0000000000a5', '00000000-0000-0000-0000-0000000000a0', 'Gone', 'member', 'adult', null),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', 'adult', 'c0000000-0000-0000-0000-00000000000c');
update public.members set status = 'removed' where id = '00000000-0000-0000-0000-0000000000a5';
insert into public.plans (id, household_id, week_start) values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-0000000000a0', public.household_today('00000000-0000-0000-0000-0000000000a0')),
  ('00000000-0000-0000-0000-0000000003a2', '00000000-0000-0000-0000-0000000000a0', public.household_today('00000000-0000-0000-0000-0000000000a0') - 7),
  ('00000000-0000-0000-0000-0000000003b1', '00000000-0000-0000-0000-0000000000b0', public.household_today('00000000-0000-0000-0000-0000000000b0'));
-- ...f0 tonight, ...f1 tomorrow, ...f2 last night, and a Carters night, ...b0.
insert into public.plan_nights (id, household_id, plan_id, date) values
  ('00000000-0000-0000-0000-0000000000f0', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1', public.household_today('00000000-0000-0000-0000-0000000000a0')),
  ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1', public.household_today('00000000-0000-0000-0000-0000000000a0') + 1),
  ('00000000-0000-0000-0000-0000000000f2', '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a2', public.household_today('00000000-0000-0000-0000-0000000000a0') - 1),
  ('00000000-0000-0000-0000-0000000000b0', '00000000-0000-0000-0000-0000000000b0', '00000000-0000-0000-0000-0000000003b1', public.household_today('00000000-0000-0000-0000-0000000000b0'));

-- Planners hand a job out ---------------------------------------------------------------------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.set_dinner_job('00000000-0000-0000-0000-0000000000a0', 'dishes', true);
select public.set_dinner_job('00000000-0000-0000-0000-0000000000a0', 'set_table', true);
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0'), '{}'::jsonb, 'a night starts with no hand picks');
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000a3');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0'), '{"dishes": "00000000-0000-0000-0000-0000000000a3"}'::jsonb,
  'a planner hands the dishes to Dee tonight');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f1'), '{}'::jsonb, 'and tomorrow is as it was: a pick changes only its night');
select is(pg_temp.entries('00000000-0000-0000-0000-0000000000f0'), 1, 'it''s logged');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).kind, 'job', 'as a job change');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).actor_member_id, '00000000-0000-0000-0000-0000000000a1'::uuid,
  'by Alice, from her token');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).before_job_picks, '{}'::jsonb, 'with nothing picked before');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).after_job_picks,
  '{"dishes": "00000000-0000-0000-0000-0000000000a3"}'::jsonb, 'and the pick after');
select ok(not (pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).restorable, 'never a pick to put back');
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'set_table', '00000000-0000-0000-0000-0000000000a4');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0') ->> 'dishes', '00000000-0000-0000-0000-0000000000a3',
  'a second job leaves the first pick alone');
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f1', 'dishes', '00000000-0000-0000-0000-0000000000a1');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f1') ->> 'dishes', '00000000-0000-0000-0000-0000000000a1',
  'any night ahead takes one, not just tonight');

-- Refusals --------------------------------------------------------------------------------------------------------------------
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f2', 'dishes', '00000000-0000-0000-0000-0000000000a3') $$,
  'FD030', null, 'a night that''s over takes none');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'laundry', '00000000-0000-0000-0000-0000000000a3') $$,
  '22023', null, 'a job Foon doesn''t know is refused');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'clear_table', '00000000-0000-0000-0000-0000000000a3') $$,
  '22023', null, 'so is one the family hasn''t turned on');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000a5') $$,
  'P0002', null, 'someone who''s been removed can''t be picked');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000b1') $$,
  'P0002', null, 'nor can someone from another household');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000ff', 'dishes', '00000000-0000-0000-0000-0000000000a3') $$,
  'P0002', null, 'nor a night that isn''t there');
select throws_ok($$ update public.plan_nights set job_picks = '{}' where id = '00000000-0000-0000-0000-0000000000f0' $$, '42501', null,
  'the column itself isn''t writable, even by a planner: the function is the only way');
select throws_ok($$ update public.plan_nights set job_picks = '[]' where id = '00000000-0000-0000-0000-0000000000f0' $$, '42501', null,
  'whatever the value');

-- Members don't hand jobs out ---------------------------------------------------------------------------------------------------
select pg_temp.as_user('e0000000-0000-0000-0000-00000000000e');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000a1') $$,
  '42501', null, 'a member who doesn''t plan can''t');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0') ->> 'dishes', '00000000-0000-0000-0000-0000000000a3', 'and the pick stands');
select throws_ok($$ select public.undo_job_pick((select max(id) from public.plan_changes where kind = 'job')) $$, '42501', null, 'or undo one');
select throws_ok($$ select public.set_dinner_job_rotation('00000000-0000-0000-0000-0000000000a0', 'week') $$, '42501', null, 'or change how the family takes turns');

-- Back to the rotation, and Undo ------------------------------------------------------------------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'set_table', null);
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0'), '{"dishes": "00000000-0000-0000-0000-0000000000a3"}'::jsonb,
  'a null puts one job back in the rotation and leaves the other');
select is(pg_temp.entries('00000000-0000-0000-0000-0000000000f0'), 3, 'a change logs');
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000a3');
select is(pg_temp.entries('00000000-0000-0000-0000-0000000000f0'), 3, 'the same pick again logs nothing');
select throws_ok($$ select public.undo_job_pick((select min(id) from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000f0')) $$,
  'FD012', null, 'an older entry is refused');
select public.undo_job_pick((select max(id) from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000f0'));
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0') ->> 'set_table', '00000000-0000-0000-0000-0000000000a4',
  'Undo puts the picks back as they were');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).kind, 'job_undo', 'and says it was an undo');
select throws_ok($$ select public.undo_job_pick((select max(id) from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000f0')) $$,
  'FD013', null, 'an undo isn''t undone');
select throws_ok($$ select public.undo_plan_change((select max(id) from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f0' and kind = 'job')) $$, 'FD013', null, 'and a pick''s Undo can''t be pointed at a job entry');

-- A hand pick after a swap leaves the swap undoable ------------------------------------------------------------------------------
select public.set_nights('00000000-0000-0000-0000-0000000003a1', jsonb_build_array(
  jsonb_build_object('id', '00000000-0000-0000-0000-0000000000f1', 'quick_pick', 'takeout')));
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f1', 'dishes', '00000000-0000-0000-0000-0000000000a3');
select lives_ok($$ select public.undo_plan_change((select max(id) from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f1' and kind = 'pick')) $$, 'a hand pick after a swap leaves the swap undoable');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f1') ->> 'dishes', '00000000-0000-0000-0000-0000000000a3',
  'and the pick stays through it: it''s the night''s, not the dish''s');

-- Jobs belong to the night, not the dish: a move leaves them where they are, and a job entry doesn't stop its Undo ----------------------
select public.set_nights('00000000-0000-0000-0000-0000000003a1', jsonb_build_array(
  jsonb_build_object('id', '00000000-0000-0000-0000-0000000000f1', 'quick_pick', 'takeout')));
select public.move_dish('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000f0', null, 'takeout', null, null);
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f1') ->> 'dishes', '00000000-0000-0000-0000-0000000000a3',
  'moving tomorrow''s dinner leaves tomorrow''s hand pick on tomorrow');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0') ->> 'dishes', '00000000-0000-0000-0000-0000000000a3',
  'and tonight''s on tonight');
select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000a1');
select lives_ok($$ select public.undo_plan_change((select max(id) from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f1' and kind = 'move')) $$, 'a hand pick after a move leaves the move undoable');
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0') ->> 'dishes', '00000000-0000-0000-0000-0000000000a1',
  'and the pick stays through the undo');

-- The rotation -------------------------------------------------------------------------------------------------------------------
select is((select settings -> 'dinner_jobs' ->> 'rotation' from public.households where id = '00000000-0000-0000-0000-0000000000a0'), null, 'nothing stored means each night');
select is(public.set_dinner_job_rotation('00000000-0000-0000-0000-0000000000a0', 'week') ->> 'rotation', 'week', 'a planner chooses each week');
select is((select settings -> 'dinner_jobs' -> 'jobs' from public.households where id = '00000000-0000-0000-0000-0000000000a0'), '["dishes", "set_table"]'::jsonb,
  'and the jobs are untouched');
select throws_ok($$ select public.set_dinner_job_rotation('00000000-0000-0000-0000-0000000000a0', 'fortnight') $$, '22023', null, 'a way of taking turns Foon doesn''t know is refused');
update public.households set settings = settings || '{"dinner_jobs": {"jobs": [], "rotation": "night"}}' where id = '00000000-0000-0000-0000-0000000000a0';
select is((select settings -> 'dinner_jobs' ->> 'rotation' from public.households where id = '00000000-0000-0000-0000-0000000000a0'), 'week',
  'a whole-settings save from a stale phone can''t change it');

-- Another household sees and changes nothing -------------------------------------------------------------------------------------
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select is((select count(*)::int from public.plan_nights where id = '00000000-0000-0000-0000-0000000000f0'), 0, 'Carol can''t read the Andersons'' night, picks included');
select is((select count(*)::int from public.plan_changes where household_id = '00000000-0000-0000-0000-0000000000a0'), 0, 'or its log');
select throws_ok($$ select public.set_dinner_job_pick('00000000-0000-0000-0000-0000000000f0', 'dishes', '00000000-0000-0000-0000-0000000000b1') $$,
  'P0002', null, 'or hand out a job on it');
select throws_ok($$ select public.undo_job_pick((select max(id) from public.plan_changes where household_id = '00000000-0000-0000-0000-0000000000a0')) $$, 'P0002', null, 'or undo one');
select throws_ok($$ select public.set_dinner_job_rotation('00000000-0000-0000-0000-0000000000a0', 'night') $$, '42501', null, 'or change how it rotates');

-- A deleted profile's id leaves ---------------------------------------------------------------------------------------------------
reset role;
delete from public.members where id = '00000000-0000-0000-0000-0000000000a4';
select is(pg_temp.picks('00000000-0000-0000-0000-0000000000f0') ? 'set_table', false, 'when Kim''s profile is deleted her pick is gone');
select is((select count(*)::int from public.plan_changes where household_id = '00000000-0000-0000-0000-0000000000a0'
  and (before_job_picks::text like '%00000000-0000-0000-0000-0000000000a4%' or after_job_picks::text like '%00000000-0000-0000-0000-0000000000a4%')),
  0, 'and her id is out of the log too, with no entry written for it');

select * from finish();
rollback;
