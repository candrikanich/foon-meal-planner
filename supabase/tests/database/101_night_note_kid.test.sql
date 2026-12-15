-- Kid-written night notes (#406): a note a kid wrote goes when their data does, and so do their words in the log, on all three
-- paths: a parent deletes everything about them, consent is withdrawn and the retention job erases their own data, and a
-- removed kid is anonymized. An adult's note stays. Nobody's erased words are written to the log as a change.
begin;
select plan(27);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.note(night uuid) returns text language sql as $$
  select note from public.plan_nights where id = night;
$$;
create function pg_temp.words_in_log(words text) returns int language sql as $$
  select count(*)::int from public.plan_changes where before_note = words or after_note = words;
$$;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'ann@example.com', 'authenticated', 'authenticated'),
  ('b0000000-0000-0000-0000-00000000000b', 'dee@example.com', 'authenticated', 'authenticated'),
  ('d0000000-0000-0000-0000-00000000000d', 'kim@example.com', 'authenticated', 'authenticated'),
  ('e0000000-0000-0000-0000-00000000000e', 'lee@example.com', 'authenticated', 'authenticated'),
  ('f0000000-0000-0000-0000-00000000000f', 'max@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, owner) values ('00000000-0000-0000-0000-0000000000a0', 'Andersons', 'a0000000-0000-0000-0000-00000000000a');
insert into public.members (id, household_id, first_name, role, age_group, guardian, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Ann', 'planner', 'adult', true, 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Dee', 'member', 'adult', false, 'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a0', 'Kim', 'member', 'kid', false, 'd0000000-0000-0000-0000-00000000000d'),
  ('00000000-0000-0000-0000-0000000000a4', '00000000-0000-0000-0000-0000000000a0', 'Lee', 'member', 'kid', false, 'e0000000-0000-0000-0000-00000000000e'),
  ('00000000-0000-0000-0000-0000000000a5', '00000000-0000-0000-0000-0000000000a0', 'Max', 'member', 'kid', false, 'f0000000-0000-0000-0000-00000000000f');
insert into public.plans (id, household_id, week_start) values
  ('00000000-0000-0000-0000-0000000003a1', '00000000-0000-0000-0000-0000000000a0', public.household_today('00000000-0000-0000-0000-0000000000a0'));
insert into public.plan_nights (id, household_id, plan_id, date)
select ('00000000-0000-0000-0000-0000000000d' || d)::uuid, '00000000-0000-0000-0000-0000000000a0', '00000000-0000-0000-0000-0000000003a1',
       public.household_today('00000000-0000-0000-0000-0000000000a0') + d
from generate_series(0, 6) d;

-- d0: Kim's own note. d1: Kim's note, then Dee replaced it (the log still holds Kim's words as the "before"). d2: Dee's note.
-- d3: Lee's note. d4: Max's note. d5: Dee's note, then Kim replaced it.
select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select public.set_night_note('00000000-0000-0000-0000-0000000000d0', 'Kim: sleepover at Zoe''s');
select public.set_night_note('00000000-0000-0000-0000-0000000000d1', 'Kim: no pasta please');
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.set_night_note('00000000-0000-0000-0000-0000000000d1', 'Dee: pasta is fine');
select public.set_night_note('00000000-0000-0000-0000-0000000000d2', 'Dee: dinner at Grandma''s');
select public.set_night_note('00000000-0000-0000-0000-0000000000d5', 'Dee: early dinner');
select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select public.set_night_note('00000000-0000-0000-0000-0000000000d5', 'Kim: late dinner');
select pg_temp.as_user('e0000000-0000-0000-0000-00000000000e');
select public.set_night_note('00000000-0000-0000-0000-0000000000d3', 'Lee: practice till 6');
select pg_temp.as_user('f0000000-0000-0000-0000-00000000000f');
select public.set_night_note('00000000-0000-0000-0000-0000000000d4', 'Max: friend over');
-- d6: Kim's note, Dee replaced it, and Ann undid that: Kim's words are back, and the entry's actor is Ann.
select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select public.set_night_note('00000000-0000-0000-0000-0000000000d6', 'Kim: bring a dish');
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select public.set_night_note('00000000-0000-0000-0000-0000000000d6', 'Dee: nothing needed');
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.undo_night_note((select max(id) from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000d6' and kind = 'note'));
reset role;

select is((select note_by from public.plan_nights where id = '00000000-0000-0000-0000-0000000000d0'), '00000000-0000-0000-0000-0000000000a3'::uuid, 'the night remembers who wrote its note');
select is((select before_note_by from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000d1' and after_note = 'Dee: pasta is fine'),
  '00000000-0000-0000-0000-0000000000a3'::uuid, 'and the log, who wrote the words a change replaced');
select is((select note_by from public.plan_nights where id = '00000000-0000-0000-0000-0000000000d1'), '00000000-0000-0000-0000-0000000000a2'::uuid, 'a replaced note is the new writer''s');

select is((select after_note_by from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000d6' and kind = 'note_undo'),
  '00000000-0000-0000-0000-0000000000a3'::uuid, 'an undo that puts Kim''s words back says whose they are, though Ann made the entry');
select is((select actor_member_id from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000d6' and kind = 'note_undo'),
  '00000000-0000-0000-0000-0000000000a1'::uuid, 'and the actor is Ann');

-- A parent deletes everything about Kim ---------------------------------------------------------------------------------------
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select public.delete_kid('00000000-0000-0000-0000-0000000000a3');
reset role;
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d0'), null, 'delete everything: the kid''s own note is gone');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d5'), null, 'including one that replaced an adult''s');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d1'), 'Dee: pasta is fine', 'an adult''s note that replaced theirs stays');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d2'), 'Dee: dinner at Grandma''s', 'and an adult''s own');
select is(pg_temp.words_in_log('Kim: no pasta please'), 0, 'their words a later change replaced are cleared from the log');
select is(pg_temp.words_in_log('Kim: sleepover at Zoe''s') + pg_temp.words_in_log('Kim: late dinner'), 0, 'and the entries they made');
select is((select count(*)::int from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000d1' and kind = 'note'), 1,
  'Dee''s entry stays as history, without Kim''s words');
select is((select count(*)::int from public.plan_changes where night_id = '00000000-0000-0000-0000-0000000000d0' and after_note is null and before_note is null
  and kind = 'note'), 0, 'nothing logs the erasure as someone changing the note');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d6'), null, 'a note an adult''s undo put back is theirs too, and goes');
select is(pg_temp.words_in_log('Kim: bring a dish'), 0, 'and the entry that restored it holds none of their words');
select is((select count(*)::int from public.plan_changes where after_note_by = '00000000-0000-0000-0000-0000000000a3'), 0, 'nor does the log point at them');
select is((select count(*)::int from public.plan_nights where note_by = '00000000-0000-0000-0000-0000000000a3'), 0, 'no night points at them');
select is((select count(*)::int from public.plan_changes where before_note_by = '00000000-0000-0000-0000-0000000000a3'), 0, 'nor does the log');

-- Consent withdrawn: the retention job erases what the kid entered ------------------------------------------------------------
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d3'), 'Lee: practice till 6', 'before it, Lee''s note stands');
update public.members set own_data_erased_at = now() where id = '00000000-0000-0000-0000-0000000000a4';
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d3'), null, 'withdrawal: Lee''s note goes with their own data');
select is(pg_temp.words_in_log('Lee: practice till 6'), 0, 'and their words in the log');
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d2'), 'Dee: dinner at Grandma''s', 'an adult''s is untouched');

-- A removed kid is anonymized ---------------------------------------------------------------------------------------------------
update public.members set anonymized_at = now() where id = '00000000-0000-0000-0000-0000000000a5';
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d4'), null, 'anonymizing a removed kid takes their note');
select is(pg_temp.words_in_log('Max: friend over'), 0, 'and their words in the log');

-- An adult isn't a kid ------------------------------------------------------------------------------------------------------------
update public.members set anonymized_at = now(), own_data_erased_at = now() where id = '00000000-0000-0000-0000-0000000000a2';
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d1'), 'Dee: pasta is fine', 'an adult''s note stays whatever happens to their profile');
delete from public.plan_changes where actor_member_id = '00000000-0000-0000-0000-0000000000a2';
delete from public.members where id = '00000000-0000-0000-0000-0000000000a2';
select is(pg_temp.note('00000000-0000-0000-0000-0000000000d1'), 'Dee: pasta is fine', 'and deleting an adult''s profile leaves their note with the family');
select is((select note_by from public.plan_nights where id = '00000000-0000-0000-0000-0000000000d1'), null, 'no longer naming them');

select * from finish();
rollback;
