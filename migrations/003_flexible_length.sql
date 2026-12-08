-- Vow: let a vow's length be changed after it starts.
-- Paste into Supabase > SQL Editor and press Run. Safe to run more than once.
--
-- Rules the server enforces:
--  * Length stays between 1 and 365 days (already a table rule).
--  * You can extend a vow, or shorten it down to today's day number, but not
--    below it, so past blips can't be cut off the record.
--  * "End early" (ending = true) may still shorten to today, as before.
--  * Closed or finished vows can't be changed.

create or replace function public.goal_lock() returns trigger
language plpgsql as $$
declare done_days int;
begin
  new.owner := old.owner; new.start_day := old.start_day; new.tz := old.tz;
  new.deadline := old.deadline; new.created_at := old.created_at;
  if old.closed then new.closed := true; end if;

  if new.days <> old.days then
    if old.closed or old.ending then
      new.days := old.days;
    else
      done_days := ((now() at time zone old.tz)::date - old.start_day) + 1;
      if new.ending and not old.ending then
        -- End early: may cut to yesterday or today, never earlier
        if new.days < greatest(done_days - 1, 1) then
          raise exception 'Can''t shorten this vow to before today';
        end if;
      elsif new.days < done_days then
        raise exception 'Can''t shorten this vow below day % (today)', done_days;
      end if;
    end if;
  end if;
  return new;
end $$;
