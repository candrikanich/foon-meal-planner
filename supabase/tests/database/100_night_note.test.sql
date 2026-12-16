-- A note on a night (#406). Any member writes it through set_night_note, up to 120 characters and never on a night that's over;
-- it's logged with who wrote it and the words before and after; any member undoes the newest one; and it stays with the night
-- through Build my week, Swap and the other pick writers. Another household can't read or write any of it.
begin;
select plan(42);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.note(night uuid) returns text language sql as $$
  select note from public.plan_nights where id = night;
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
  ('d0000000-0000-0000-0000-00000000000d', 'kim@example.com', 'authenticated', 'authenticated'),
  ('e0000000-0000-0000-0000-00000000000e', 'dee@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', 'c0000000-0000-0000-0000-00000000000c');
-- Alice plans, Dee is a member, Kim a kid with her own account, and Carol plans another household.
insert into public.members (id, household_id, first_name, role, age_group, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Alice', 'planner', 'adult', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a0', 'Dee', 'member', 'adult', 'e0000000-0000-0000-0000-00000000000e'),
  ('00000000-0000-0000-0000-0000000000a4', '00000000-0000-0000-0000-0000000000a0', 'Kim', 'member', 'kid', 'd0000000-0000-0000-0000-00000000000d'),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', 'adult', 'c0000000-0000-0000-0000-00000000000c');
insert into public.meals (id, household_id, name) values
  ('00000000-0000-0000-0000-0000000002a1', '00000000-0000-0000-0000-0000000000a0', 'Chili'),
  ('00000000-0000-0000-0000-0000000002a2', '00000000-0000-0000-0000-0000000000a0', 'Tacos');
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

-- Any member writes it ------------------------------------------------------------------------------------------------------
select pg_temp.as_user('e0000000-0000-0000-0000-00000000000e');
select public.set_night_note('00000000-0000-0000-0000-0000000000f0', '  Dinner at Grandma''s  ');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Dinner at Grandma''s', 'a member who doesn''t plan adds a note, trimmed');
select is(pg_temp.entries('00000000-0000-0000-0000-0000000000f0'), 1, 'it''s logged');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).kind, 'note', 'as a note');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).actor_member_id, '00000000-0000-0000-0000-0000000000a3'::uuid, 'by Dee, from her token');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).before_note, null, 'with nothing before');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).after_note, 'Dinner at Grandma''s', 'and the words after');
select ok(not (pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).restorable, 'never a pick to put back');

select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select public.set_night_note('00000000-0000-0000-0000-0000000000f1', 'Nora has practice till 6');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f1'), 'Nora has practice till 6', 'a kid with her own account can too');

select pg_temp.as_user('e0000000-0000-0000-0000-00000000000e');
select throws_ok($$ update public.plan_nights set note = 'sneaky' where id = '00000000-0000-0000-0000-0000000000f0' $$, '42501', null,
  'the column itself isn''t writable: the function is the only way');
select throws_ok($$ select public.set_night_note('00000000-0000-0000-0000-0000000000f0', repeat('x', 121)) $$, '23514', null,
  'more than 120 characters is refused by the server');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Dinner at Grandma''s', 'and the old note stands');
select lives_ok($$ select public.set_night_note('00000000-0000-0000-0000-0000000000f0', repeat('x', 120)) $$, '120 is fine');
select is(char_length(pg_temp.note('00000000-0000-0000-0000-0000000000f0')), 120, 'and is kept whole');
select throws_ok($$ select public.set_night_note('00000000-0000-0000-0000-0000000000f2', 'Too late') $$, 'FD030', null, 'a night that''s over has no notes');
select throws_ok($$ select public.set_night_note('00000000-0000-0000-0000-0000000000ff', 'Nobody''s night') $$, 'P0002', null,
  'nor does one that isn''t there');

-- Same words twice: nothing changed, so nothing's logged. Blank clears it.
select public.set_night_note('00000000-0000-0000-0000-0000000000f0', 'Dinner at Grandma''s');
select is(pg_temp.entries('00000000-0000-0000-0000-0000000000f0'), 3, 'a change to the words logs');
select public.set_night_note('00000000-0000-0000-0000-0000000000f0', 'Dinner at Grandma''s');
select is(pg_temp.entries('00000000-0000-0000-0000-0000000000f0'), 3, 'the same words again log nothing');
select public.set_night_note('00000000-0000-0000-0000-0000000000f0', '   ');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), null, 'a blank note removes it');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).before_note, 'Dinner at Grandma''s', 'and the log keeps what it said');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).after_note, null, 'and that it''s gone');
select public.set_night_note('00000000-0000-0000-0000-0000000000f0', 'Dinner at Grandma''s');

-- Another household sees and changes nothing ----------------------------------------------------------------------------------
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select is((select count(*)::int from public.plan_nights where id = '00000000-0000-0000-0000-0000000000f0'), 0, 'Carol can''t read the Andersons'' night');
select is((select count(*)::int from public.plan_changes where household_id = '00000000-0000-0000-0000-0000000000a0'), 0, 'or its log');
select throws_ok($$ select public.set_night_note('00000000-0000-0000-0000-0000000000f0', 'Hello from next door') $$, 'P0002', null, 'or write a note on it');
select throws_ok($$ select public.undo_night_note((select max(id) from public.plan_changes)) $$, 'P0002', null, 'or undo one');
select public.set_night_note('00000000-0000-0000-0000-0000000000b0', 'Her own');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000b0'), 'Her own', 'though her own night takes one');
reset role;
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Dinner at Grandma''s', 'the Andersons'' note is as it was');
select is((select count(*)::int from public.plan_changes where household_id = '00000000-0000-0000-0000-0000000000b0' and kind = 'note'), 1,
  'and each household logs its own');
select throws_ok($$ update public.plan_nights set note = repeat('x', 121) where id = '00000000-0000-0000-0000-0000000000f0' $$, '23514', null,
  'a write that skips the function still meets the limit');
select ok(not has_function_privilege('anon', 'public.set_night_note(uuid, text)', 'execute'), 'signed-out callers can''t write one');
select ok(not has_function_privilege('anon', 'public.undo_night_note(bigint)', 'execute'), 'or undo one');

-- It stays with the night -----------------------------------------------------------------------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.set_nights('00000000-0000-0000-0000-0000000003a1', jsonb_build_array(
  jsonb_build_object('id', '00000000-0000-0000-0000-0000000000f0', 'meal_id', '00000000-0000-0000-0000-0000000002a1'),
  jsonb_build_object('id', '00000000-0000-0000-0000-0000000000f1', 'quick_pick', 'takeout')));
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Dinner at Grandma''s', 'Build my week leaves the note');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f1'), 'Nora has practice till 6', 'on every night it built');
update public.plan_nights set meal_id = '00000000-0000-0000-0000-0000000002a2', locked = true where id = '00000000-0000-0000-0000-0000000000f0';
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Dinner at Grandma''s', 'and so does Swap: the note is the night''s, not the dish''s');

-- Undo ------------------------------------------------------------------------------------------------------------------------
-- The swap is the night's pick change; a note after it must not stop a planner undoing it.
select pg_temp.as_user('e0000000-0000-0000-0000-00000000000e');
select public.set_night_note('00000000-0000-0000-0000-0000000000f0', 'Grandma is bringing dessert');
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select throws_ok($$ select public.undo_plan_change((select max(id) from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f0' and kind = 'note')) $$, 'FD013', null, 'a planner''s Undo of a pick can''t be pointed at a note');
select lives_ok($$ select public.undo_plan_change((select max(id) from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f0' and kind = 'pick')) $$, 'a note after a swap leaves the swap undoable');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Grandma is bringing dessert', 'and the note stays through it');

-- Any member undoes the newest note change, once, and only while the night still holds those words.
select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select throws_ok($$ select public.undo_night_note((select id from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f0' and kind = 'note' order by id limit 1)) $$, 'FD012', null, 'an older note entry is refused');
select public.undo_night_note((select max(id) from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000f0' and kind = 'note'));
select is(pg_temp.note('00000000-0000-0000-0000-0000000000f0'), 'Dinner at Grandma''s', 'Kim undoes Dee''s note: the words before are back');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).kind, 'note_undo', 'and it says it was an undo');
select is((pg_temp.last_change('00000000-0000-0000-0000-0000000000f0')).actor_member_id, '00000000-0000-0000-0000-0000000000a4'::uuid, 'by Kim');
select throws_ok($$ select public.undo_night_note((select max(id) from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000f0')) $$,
  'FD013', null, 'an undo isn''t undone: write the note again');
select throws_ok($$ select public.undo_night_note((select max(id) from public.plan_changes
  where night_id = '00000000-0000-0000-0000-0000000000f0' and kind = 'note')) $$, 'FD012', null, 'and the entry it undid is spent');

select * from finish();
rollback;
