-- Two food rules that steer what Build my week picks (#410): keep weeknights quick, and meat-free nights. They live in the
-- same households.settings.food_rules list as the skip rules and are written by the same set_food_rule, under the same lock,
-- so the trigger that keeps that key from every other write already covers them:
--   {"avoid": "quick_weeknights", "days": [1, 2, 3, 4]}   ISO weekdays; no entry means off
--   {"avoid": "meat_free_nights", "count": 2}              1 to 7 nights a week; no entry means off
-- on_nights carries their value as text, so the function keeps its signature and older apps keep calling it: "1,2,3,4" or
-- "2". Null takes the rule away (so does "0" for the count). Skip rules (meat, pork, shellfish) work as they did. Both
-- are read on the device, so an older app ignores them and its saves keep them. No table changes: tenancy is unchanged,
-- and only a planner of the household can write.

create or replace function public.set_food_rule(target_household uuid, avoid text, on_nights text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  rules jsonb;
  entry jsonb := null;
begin
  if not public.is_household_planner(target_household) then
    raise exception 'only planners set food rules' using errcode = '42501';
  end if;

  if avoid in ('meat', 'pork', 'shellfish') then
    if on_nights is not null and on_nights not in ('lent_fridays', 'fridays', 'every_night') then
      raise exception 'not a food rule Foon can recognize' using errcode = '22023';
    end if;
    if on_nights is not null then
      entry := jsonb_build_object('avoid', avoid, 'when', on_nights);
    end if;
  elsif avoid = 'quick_weeknights' then
    if on_nights is not null then
      if on_nights !~ '^[1-7](,[1-7]){0,6}$' then
        raise exception 'not a food rule Foon can recognize' using errcode = '22023';
      end if;
      entry := jsonb_build_object('avoid', avoid, 'days', (
        select jsonb_agg(day order by day)
        from (select distinct part::int as day from unnest(string_to_array(on_nights, ',')) as part) as days
      ));
    end if;
  elsif avoid = 'meat_free_nights' then
    if on_nights is not null and on_nights !~ '^[0-7]$' then
      raise exception 'not a food rule Foon can recognize' using errcode = '22023';
    end if;
    if on_nights is not null and on_nights <> '0' then
      entry := jsonb_build_object('avoid', avoid, 'count', on_nights::int);
    end if;
  else
    raise exception 'not a food rule Foon can recognize' using errcode = '22023';
  end if;

  select settings -> 'food_rules' into rules from public.households where id = target_household for update;

  select coalesce(jsonb_agg(rule order by position), '[]'::jsonb) into rules
  from jsonb_array_elements(case when jsonb_typeof(rules) = 'array' then rules else '[]'::jsonb end)
       with ordinality as entries (rule, position)
  where rule ->> 'avoid' is distinct from avoid;

  if entry is not null then
    rules := rules || entry;
  end if;

  update public.households set settings = settings || jsonb_build_object('food_rules', rules)
  where id = target_household;
  return rules;
end;
$$;
