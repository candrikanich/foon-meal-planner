-- Renaming the household (#412): a planner (or the owner) may; a member, another household's planner and a signed-out
-- session may not, and the server holds the name to 1 to 50 characters whatever the app sends.
begin;
select plan(19);

create function pg_temp.as_user(uid uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true),
         set_config('role', 'authenticated', true);
$$;
create function pg_temp.as_postgres() returns void language sql as $$
  select set_config('role', 'postgres', true);
$$;

insert into auth.users (id, email, aud, role) values
  ('a0000000-0000-0000-0000-00000000000a', 'owen@example.com', 'authenticated', 'authenticated'),
  ('b0000000-0000-0000-0000-00000000000b', 'bob@example.com', 'authenticated', 'authenticated'),
  ('c0000000-0000-0000-0000-00000000000c', 'carol@example.com', 'authenticated', 'authenticated'),
  ('d0000000-0000-0000-0000-00000000000d', 'dana@example.com', 'authenticated', 'authenticated');
insert into public.households (id, name, emoji, owner) values
  ('00000000-0000-0000-0000-0000000000a0', 'Andersons', '🏡', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000b0', 'Carters', '🌮', 'c0000000-0000-0000-0000-00000000000c');
insert into public.members (id, household_id, first_name, role, guardian, age_group, user_id) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a0', 'Owen', 'planner', true, 'adult', 'a0000000-0000-0000-0000-00000000000a'),
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a0', 'Bob', 'member', false, 'adult', 'b0000000-0000-0000-0000-00000000000b'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a0', 'Dana', 'planner', false, 'adult', 'd0000000-0000-0000-0000-00000000000d'),
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b0', 'Carol', 'planner', true, 'adult', 'c0000000-0000-0000-0000-00000000000c');

-- A member can't, and nothing changes.
select pg_temp.as_user('b0000000-0000-0000-0000-00000000000b');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', 'Bobs', '🍕') $$, '42501', null, 'a member can''t rename');
-- Another household's planner can't either.
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', 'Carters now', '🍕') $$, '42501', null,
  'another household''s planner can''t rename');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000f0', 'Nobody', null) $$, '42501', null,
  'nor can anyone rename a household that isn''t there');
-- Signed out.
select set_config('request.jwt.claims', '', true);
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', 'Anon', null) $$, '42501', null, 'a signed-out session can''t');

-- Another household can't read it: the new name never leaves its household.
select pg_temp.as_user('c0000000-0000-0000-0000-00000000000c');
select is((select count(*)::int from public.households where id = '00000000-0000-0000-0000-0000000000a0'), 0,
  'another household can''t read the household row');

select pg_temp.as_postgres();
select is((select name || ' ' || emoji from public.households where id = '00000000-0000-0000-0000-0000000000a0'), 'Andersons 🏡',
  'the refused attempts changed nothing');

-- A planner who isn't the owner may.
select pg_temp.as_user('d0000000-0000-0000-0000-00000000000d');
select lives_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', 'The Andersons', '🌻') $$, 'a planner renames');
select pg_temp.as_postgres();
select is((select name || ' ' || emoji from public.households where id = '00000000-0000-0000-0000-0000000000a0'), 'The Andersons 🌻',
  'the name and emoji changed');
select is((select name from public.households where id = '00000000-0000-0000-0000-0000000000b0'), 'Carters', 'the other household is untouched');

-- The owner may, and the name is trimmed.
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select lives_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', '  The Andersons  ', '  🍝  ') $$, 'the owner renames');
select pg_temp.as_postgres();
select is((select name || '|' || emoji from public.households where id = '00000000-0000-0000-0000-0000000000a0'), 'The Andersons|🍝',
  'both are trimmed');

-- Same rules as setup.
select pg_temp.as_user('a0000000-0000-0000-0000-00000000000a');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', '', null) $$, '22023', null, 'blank is refused');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', E'  \n ', null) $$, '22023', null,
  'so is only whitespace');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', null, null) $$, '22023', null, 'and null');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', repeat('x', 51), null) $$, '22023', null,
  '51 characters is too long');
select lives_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', repeat('x', 50), null) $$, '50 is fine');
select throws_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', 'Ok', repeat('🍕', 17)) $$, '22023', null,
  'an emoji over 16 characters is refused');

-- A blank emoji means none; the settings are left alone.
select lives_ok($$ select public.rename_household('00000000-0000-0000-0000-0000000000a0', 'The Andersons', '  ') $$, 'a blank emoji');
select pg_temp.as_postgres();
select is((select emoji from public.households where id = '00000000-0000-0000-0000-0000000000a0'), null, 'means none');

select * from finish();
rollback;
