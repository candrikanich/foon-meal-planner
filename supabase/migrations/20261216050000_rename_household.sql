-- Rename the household (#412): the name and emoji that Family shows, the invite text carries and everyone sees.
-- Planners (and the owner, who counts as one) change them; a member, another household's planner and a signed-out
-- session are refused here, whatever the app shows. The name is held to the same 1 to 50 characters as setup, after
-- trimming, and the emoji to the column's 16 (blank means none). Nothing else on the household is touched, so a stale copy
-- of the settings can't ride along.

create function public.rename_household(target_household uuid, new_name text, new_emoji text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  -- Whitespace in the app's sense (newlines too), which btrim alone would leave.
  trimmed_name text := regexp_replace(coalesce(new_name, ''), '^\s+|\s+$', '', 'g');
  trimmed_emoji text := nullif(regexp_replace(coalesce(new_emoji, ''), '^\s+|\s+$', '', 'g'), '');
begin
  if not public.is_household_planner(target_household) then
    raise exception 'only a planner renames the household' using errcode = '42501';
  end if;
  if char_length(trimmed_name) not between 1 and 50 then
    raise exception 'a household name is 1 to 50 characters' using errcode = '22023';
  end if;
  if char_length(trimmed_emoji) > 16 then
    raise exception 'a household emoji is at most 16 characters' using errcode = '22023';
  end if;

  update public.households set name = trimmed_name, emoji = trimmed_emoji where id = target_household;
end;
$$;

revoke execute on function public.rename_household(uuid, text, text) from public, anon;
grant execute on function public.rename_household(uuid, text, text) to authenticated;
