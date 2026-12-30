

-- Admin console and basic suspicious-statistics review.
-- Run this addition in Supabase SQL Editor after the existing schema.
create table if not exists public.game_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  granted_at timestamptz not null default now()
);
alter table public.game_admins enable row level security;

create or replace function public.is_game_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.game_admins
    where user_id = auth.uid()
  );
$$;

revoke all on function public.is_game_admin() from public;
grant execute on function public.is_game_admin() to authenticated;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='profiles' and policyname='Admins can read all profiles') then
    create policy "Admins can read all profiles" on public.profiles for select to authenticated using (public.is_game_admin());
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='player_stats' and policyname='Admins can read all player stats') then
    create policy "Admins can read all player stats" on public.player_stats for select to authenticated using (public.is_game_admin());
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='game_admins' and policyname='Admins can read admin list') then
    create policy "Admins can read admin list" on public.game_admins for select to authenticated using (public.is_game_admin() or user_id=auth.uid());
  end if;
end $$;

create table if not exists public.cheat_reviews (
  user_id uuid primary key references auth.users(id) on delete cascade,
  status text not null default 'investigating' check (status in ('investigating','cleared','watch')),
  note text not null default '',
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);
alter table public.cheat_reviews enable row level security;

-- RLS decides which rows admins may access; SQL privileges allow the
-- authenticated client to issue the SELECT/INSERT/UPDATE requests.
grant select, insert, update on table public.cheat_reviews to authenticated;

do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='cheat_reviews' and policyname='Admins manage cheat reviews') then
    create policy "Admins manage cheat reviews" on public.cheat_reviews
    for all to authenticated
    using (public.is_game_admin())
    with check (public.is_game_admin());
  end if;
end $$;

-- Only the first account registered with username koasa2546-admin becomes administrator.
-- Admin permission is stored against that account's immutable Auth UUID.
-- Other usernames are never promoted by this trigger.

-- When this setup script is run, select the earliest matching account only.
-- This also removes any accidental grants from earlier versions of this setup.
delete from public.game_admins;

insert into public.game_admins(user_id)
select id
from auth.users
where lower(coalesce(raw_user_meta_data->>'username', split_part(email,'@',1))) = 'koasa2546-admin'
order by created_at asc, id asc
limit 1
on conflict (user_id) do nothing;

create or replace function public.grant_first_named_admin()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if lower(coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1))) = 'koasa2546-admin' then
    -- Serialize simultaneous registrations with this exact username.
    perform pg_advisory_xact_lock(hashtext('ink-battle-koasa2546-admin'));
    if not exists (select 1 from public.game_admins) then
      insert into public.game_admins(user_id)
      values (new.id)
      on conflict (user_id) do nothing;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_first_admin on auth.users;
drop trigger if exists on_auth_user_created_first_named_admin on auth.users;
create trigger on_auth_user_created_first_named_admin
after insert on auth.users
for each row execute function public.grant_first_named_admin();

-- Verify the account UUID currently holding admin permission.
select
  a.user_id,
  coalesce(u.raw_user_meta_data->>'username', split_part(u.email,'@',1)) as admin_username,
  u.created_at
from public.game_admins a
join auth.users u on u.id = a.user_id;
