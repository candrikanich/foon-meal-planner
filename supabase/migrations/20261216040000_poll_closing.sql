-- Choose when a tonight poll closes (#411). A preset sends minutes, "at a time" sends the moment. Either way it has to close
-- no sooner than ten minutes from now and no later than tonight's dinner, and the server holds that line, not only the app.
-- Too soon is refused; too late is capped at the latest (dinner, or ten minutes out when dinner's closer than that), so an older
-- build sending 15, 30 or 60 minutes, or the app's rounded earliest time after dinner, still starts a poll.
-- The poll's push timing already reads closes_at, so it follows. Replaces the three-argument function (the last version of it).

drop function public.start_tonight_poll(uuid, integer, jsonb);

create function public.start_tonight_poll(target_night uuid, minutes integer, choices jsonb, close_at timestamptz default null)
returns public.polls
language plpgsql security definer set search_path = ''
as $$
declare
  night public.plan_nights;
  starter uuid;
  choice jsonb;
  resolved jsonb := '[]';
  dish public.meals;
  stash public.freezer_stash;
  started public.polls;
  asked_at timestamptz := clock_timestamp();
  closing timestamptz;
  dinner timestamptz;
begin
  -- Held to the end, so two phones starting at once can't both find no poll open.
  select * into night from public.plan_nights where id = target_night for update;
  if night.id is null or not public.is_household_member(night.household_id) then
    raise exception 'no night %', target_night using errcode = 'P0002';
  end if;
  if night.date <> public.household_today(night.household_id) then
    raise exception 'a poll is only for tonight' using errcode = '22023';
  end if;
  if exists (select 1 from public.meal_logs where night_id = night.id) then
    raise exception 'dinner''s already logged' using errcode = 'FD017';
  end if;
  if exists (select 1 from public.polls where night_id = night.id and closes_at > clock_timestamp()) then
    raise exception 'a poll is already open' using errcode = 'FD018';
  end if;
  -- Minutes (a preset) or a moment (a chosen time), never both. Either way it closes between ten minutes from now and dinner;
  -- with dinner closer than that, or gone, ten minutes is still what voting gets. The cap is never below the floor.
  if (minutes is null) = (close_at is null) then
    raise exception 'give minutes or a closing time' using errcode = '22023';
  end if;
  closing := coalesce(close_at, asked_at + make_interval(mins => minutes));
  dinner := public.night_dinner_at(night.id);
  if closing < asked_at + interval '10 minutes' then
    raise exception 'a poll stays open for at least 10 minutes' using errcode = 'FD021';
  end if;
  closing := least(closing, greatest(dinner, asked_at + interval '10 minutes'));
  if jsonb_typeof(choices) is distinct from 'array' or jsonb_array_length(choices) not between 2 and 6 then
    raise exception 'a poll has 2 to 6 options' using errcode = '22023';
  end if;

  select id into starter from public.members
  where household_id = night.household_id and user_id = (select auth.uid());

  for choice in select value from jsonb_array_elements(choices) loop
    if jsonb_typeof(choice) is distinct from 'object' then
      raise exception 'an option is a quick pick, a dish, or something from the freezer' using errcode = '22023';
    end if;
    if choice ? 'quick_pick' then
      if not exists (select 1 from pg_catalog.pg_enum e
                     where e.enumtypid = 'public.quick_pick'::regtype and e.enumlabel = choice ->> 'quick_pick') then
        raise exception 'no quick pick %', choice ->> 'quick_pick' using errcode = '22023';
      end if;
      resolved := resolved || jsonb_build_array(jsonb_build_object('quick_pick', choice ->> 'quick_pick'));
    elsif choice ? 'freezer_item_id' then
      select * into stash from public.freezer_stash
      where id = (choice ->> 'freezer_item_id')::uuid and household_id = night.household_id and state = 'in';
      select * into dish from public.meals where id = stash.meal_id and status in ('active', 'trial');
      if stash.id is null or dish.id is null then
        raise exception 'that isn''t in the freezer' using errcode = '22023';
      end if;
      resolved := resolved || jsonb_build_array(
        jsonb_build_object('meal_id', dish.id, 'name', dish.name, 'freezer_item_id', stash.id));
    elsif choice ? 'meal_id' then
      select * into dish from public.meals
      where id = (choice ->> 'meal_id')::uuid and household_id = night.household_id and status in ('active', 'trial');
      if dish.id is null then
        raise exception 'that dish isn''t in rotation' using errcode = '22023';
      end if;
      resolved := resolved || jsonb_build_array(jsonb_build_object('meal_id', dish.id, 'name', dish.name));
    else
      raise exception 'an option is a quick pick, a dish, or something from the freezer' using errcode = '22023';
    end if;
  end loop;

  if (select count(distinct coalesce(value ->> 'quick_pick', value ->> 'meal_id')) from jsonb_array_elements(resolved))
     <> jsonb_array_length(resolved) then
    raise exception 'an option is on there twice' using errcode = '22023';
  end if;

  insert into public.polls (household_id, night_id, started_by, options, closes_at)
  values (night.household_id, night.id, starter, resolved, closing)
  returning * into started;
  return started;
end;
$$;


revoke execute on function public.start_tonight_poll(uuid, integer, jsonb, timestamptz) from public, anon;
grant execute on function public.start_tonight_poll(uuid, integer, jsonb, timestamptz) to authenticated;
