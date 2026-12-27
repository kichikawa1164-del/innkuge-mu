-- INK BATTLE ONLINE: account data setup
-- Safe to run again: this script does not DROP tables, policies, triggers, or data.

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null unique,
  display_name text not null default '',
  avatar text not null default '🦑',
  created_at timestamptz not null default now()
);

create table if not exists public.player_stats (
  user_id uuid primary key references auth.users(id) on delete cascade,
  wins integer not null default 0 check (wins >= 0),
  losses integer not null default 0 check (losses >= 0),
  draws integer not null default 0 check (draws >= 0),
  matches integer not null default 0 check (matches >= 0),
  painted_cells bigint not null default 0 check (painted_cells >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.weapon_usage (
  user_id uuid not null references auth.users(id) on delete cascade,
  weapon_id integer not null check (weapon_id between 0 and 9),
  uses bigint not null default 0 check (uses >= 0),
  primary key (user_id, weapon_id)
);

create table if not exists public.friend_requests (
  id bigint generated always as identity primary key,
  sender_id uuid not null references auth.users(id) on delete cascade,
  receiver_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending','accepted','rejected')),
  created_at timestamptz not null default now(),
  unique (sender_id, receiver_id),
  check (sender_id <> receiver_id)
);

create table if not exists public.user_titles (
  user_id uuid not null references auth.users(id) on delete cascade,
  title_id text not null,
  earned_at timestamptz not null default now(),
  primary key (user_id, title_id)
);

create table if not exists public.user_skins (
  user_id uuid not null references auth.users(id) on delete cascade,
  skin_id text not null,
  unlocked_at timestamptz not null default now(),
  primary key (user_id, skin_id)
);

create table if not exists public.user_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  ink_color text not null default '#16c9ff',
  equipped_skin text not null default 'default',
  equipped_title text not null default '',
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;
alter table public.player_stats enable row level security;
alter table public.weapon_usage enable row level security;
alter table public.friend_requests enable row level security;
alter table public.user_titles enable row level security;
alter table public.user_skins enable row level security;
alter table public.user_settings enable row level security;

-- Create each policy only if it is not already present.
do $$
begin
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='profiles' and policyname='Profiles are publicly readable') then
    create policy "Profiles are publicly readable" on public.profiles for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='profiles' and policyname='Users edit own profile') then
    create policy "Users edit own profile" on public.profiles for update to authenticated using (auth.uid()=id) with check (auth.uid()=id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='player_stats' and policyname='Stats are publicly readable') then
    create policy "Stats are publicly readable" on public.player_stats for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='player_stats' and policyname='Users manage own stats') then
    create policy "Users manage own stats" on public.player_stats for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='weapon_usage' and policyname='Weapon usage readable') then
    create policy "Weapon usage readable" on public.weapon_usage for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='weapon_usage' and policyname='Users manage own weapon usage') then
    create policy "Users manage own weapon usage" on public.weapon_usage for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='friend_requests' and policyname='Friend requests visible to participants') then
    create policy "Friend requests visible to participants" on public.friend_requests for select to authenticated using (auth.uid()=sender_id or auth.uid()=receiver_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='friend_requests' and policyname='Users send friend requests') then
    create policy "Users send friend requests" on public.friend_requests for insert to authenticated with check (auth.uid()=sender_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='friend_requests' and policyname='Receivers respond to friend requests') then
    create policy "Receivers respond to friend requests" on public.friend_requests for update to authenticated using (auth.uid()=receiver_id) with check (auth.uid()=receiver_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_titles' and policyname='Titles are publicly readable') then
    create policy "Titles are publicly readable" on public.user_titles for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_titles' and policyname='Users manage own titles') then
    create policy "Users manage own titles" on public.user_titles for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_skins' and policyname='Skins are publicly readable') then
    create policy "Skins are publicly readable" on public.user_skins for select using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_skins' and policyname='Users manage own skins') then
    create policy "Users manage own skins" on public.user_skins for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
  end if;
  if not exists (select 1 from pg_policies where schemaname='public' and tablename='user_settings' and policyname='Users manage own settings') then
    create policy "Users manage own settings" on public.user_settings for all to authenticated using (auth.uid()=user_id) with check (auth.uid()=user_id);
  end if;
end
$$;

-- Create a profile and starter data whenever a new Auth account is registered.
create or replace function public.create_inkbattle_profile()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  chosen_username text;
begin
  chosen_username := coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1));
  insert into public.profiles(id, username, display_name)
  values (new.id, chosen_username, chosen_username)
  on conflict (id) do nothing;
  insert into public.player_stats(user_id) values (new.id) on conflict do nothing;
  insert into public.user_settings(user_id) values (new.id) on conflict do nothing;
  insert into public.user_skins(user_id, skin_id) values (new.id, 'default') on conflict do nothing;
  return new;
end;
$$;

do $$
begin
  if not exists (select 1 from pg_trigger where tgname='on_inkbattle_user_created' and tgrelid='auth.users'::regclass and not tgisinternal) then
    create trigger on_inkbattle_user_created
    after insert on auth.users
    for each row execute function public.create_inkbattle_profile();
  end if;
end
$$;

-- Add starter rows for accounts that already exist.
insert into public.profiles(id, username, display_name)
select u.id,
       coalesce(u.raw_user_meta_data->>'username', split_part(u.email,'@',1)),
       coalesce(u.raw_user_meta_data->>'username', split_part(u.email,'@',1))
from auth.users u
on conflict (id) do nothing;

insert into public.player_stats(user_id)
select id from auth.users
on conflict do nothing;

insert into public.user_settings(user_id)
select id from auth.users
on conflict do nothing;

insert into public.user_skins(user_id, skin_id)
select id, 'default' from auth.users
on conflict do nothing;

create or replace view public.global_leaderboard as
select p.id, p.username, p.display_name, p.avatar,
       s.wins, s.losses, s.draws, s.matches, s.painted_cells,
       case when s.matches=0 then 0 else round((s.wins::numeric/s.matches)*100,1) end as win_rate
from public.profiles p
join public.player_stats s on s.user_id=p.id;

grant select on public.global_leaderboard to anon, authenticated;
grant select, update on public.profiles to authenticated;
grant select, insert, update on public.player_stats to authenticated;
grant select, insert, update on public.weapon_usage to authenticated;
grant select, insert, update on public.friend_requests to authenticated;
grant select, insert, update on public.user_titles to authenticated;
grant select, insert, update on public.user_skins to authenticated;
grant select, insert, update on public.user_settings to authenticated;
