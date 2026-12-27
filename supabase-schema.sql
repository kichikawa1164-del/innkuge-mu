-- INK BATTLE ONLINE account features
-- Run this entire file in Supabase SQL Editor.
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
  primary key(user_id,weapon_id)
);
create table if not exists public.friend_requests (
  id bigint generated always as identity primary key,
  sender_id uuid not null references auth.users(id) on delete cascade,
  receiver_id uuid not null references auth.users(id) on delete cascade,
  status text not null default 'pending' check(status in ('pending','accepted','rejected')),
  created_at timestamptz not null default now(),
  unique(sender_id,receiver_id),
  check(sender_id <> receiver_id)
);
create table if not exists public.user_titles (
  user_id uuid not null references auth.users(id) on delete cascade,
  title_id text not null,
  earned_at timestamptz not null default now(),
  primary key(user_id,title_id)
);
create table if not exists public.user_skins (
  user_id uuid not null references auth.users(id) on delete cascade,
  skin_id text not null,
  unlocked_at timestamptz not null default now(),
  primary key(user_id,skin_id)
);
create table if not exists public.user_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  ink_color text not null default '#16c9ff',
  equipped_skin text not null default 'default',
  equipped_title text not null default '',
  updated_at timestamptz not null default now()
);

create or replace function public.create_inkbattle_profile()
returns trigger language plpgsql security definer set search_path=public
as $$
begin
  insert into public.profiles(id,username,display_name)
  values(new.id, coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1)),
         coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1)))
  on conflict(id) do nothing;
  insert into public.player_stats(user_id) values(new.id) on conflict do nothing;
  insert into public.user_settings(user_id) values(new.id) on conflict do nothing;
  insert into public.user_skins(user_id,skin_id) values(new.id,'default') on conflict do nothing;
  return new;
end;
$$;
drop trigger if exists on_inkbattle_user_created on auth.users;
create trigger on_inkbattle_user_created after insert on auth.users
for each row execute procedure public.create_inkbattle_profile();

-- Backfill accounts that were created before this schema was installed.
insert into public.profiles(id,username,display_name)
select u.id,
       coalesce(u.raw_user_meta_data->>'username',split_part(u.email,'@',1)),
       coalesce(u.raw_user_meta_data->>'username',split_part(u.email,'@',1))
from auth.users u
on conflict(id) do nothing;
insert into public.player_stats(user_id) select id from auth.users on conflict do nothing;
insert into public.user_settings(user_id) select id from auth.users on conflict do nothing;
insert into public.user_skins(user_id,skin_id) select id,'default' from auth.users on conflict do nothing;

alter table public.profiles enable row level security;
alter table public.player_stats enable row level security;
alter table public.weapon_usage enable row level security;
alter table public.friend_requests enable row level security;
alter table public.user_titles enable row level security;
alter table public.user_skins enable row level security;
alter table public.user_settings enable row level security;

drop policy if exists "Profiles are publicly readable" on public.profiles;
create policy "Profiles are publicly readable" on public.profiles for select using(true);
drop policy if exists "Users edit own profile" on public.profiles;
create policy "Users edit own profile" on public.profiles for update to authenticated using(auth.uid()=id) with check(auth.uid()=id);
drop policy if exists "Stats are publicly readable" on public.player_stats;
create policy "Stats are publicly readable" on public.player_stats for select using(true);
drop policy if exists "Users manage own stats" on public.player_stats;
create policy "Users manage own stats" on public.player_stats for all to authenticated using(auth.uid()=user_id) with check(auth.uid()=user_id);
drop policy if exists "Weapon usage readable" on public.weapon_usage;
create policy "Weapon usage readable" on public.weapon_usage for select using(true);
drop policy if exists "Users manage own weapon usage" on public.weapon_usage;
create policy "Users manage own weapon usage" on public.weapon_usage for all to authenticated using(auth.uid()=user_id) with check(auth.uid()=user_id);
drop policy if exists "Friend requests visible to participants" on public.friend_requests;
create policy "Friend requests visible to participants" on public.friend_requests for select to authenticated using(auth.uid()=sender_id or auth.uid()=receiver_id);
drop policy if exists "Users send friend requests" on public.friend_requests;
create policy "Users send friend requests" on public.friend_requests for insert to authenticated with check(auth.uid()=sender_id);
drop policy if exists "Receivers respond to friend requests" on public.friend_requests;
create policy "Receivers respond to friend requests" on public.friend_requests for update to authenticated using(auth.uid()=receiver_id) with check(auth.uid()=receiver_id);
drop policy if exists "Titles are publicly readable" on public.user_titles;
create policy "Titles are publicly readable" on public.user_titles for select using(true);
drop policy if exists "Users manage own titles" on public.user_titles;
create policy "Users manage own titles" on public.user_titles for all to authenticated using(auth.uid()=user_id) with check(auth.uid()=user_id);
drop policy if exists "Skins are publicly readable" on public.user_skins;
create policy "Skins are publicly readable" on public.user_skins for select using(true);
drop policy if exists "Users manage own skins" on public.user_skins;
create policy "Users manage own skins" on public.user_skins for all to authenticated using(auth.uid()=user_id) with check(auth.uid()=user_id);
drop policy if exists "Users manage own settings" on public.user_settings;
create policy "Users manage own settings" on public.user_settings for all to authenticated using(auth.uid()=user_id) with check(auth.uid()=user_id);

create or replace view public.global_leaderboard as
select p.id,p.username,p.display_name,p.avatar,
       s.wins,s.losses,s.draws,s.matches,s.painted_cells,
       case when s.matches=0 then 0 else round((s.wins::numeric/s.matches)*100,1) end as win_rate
from public.profiles p join public.player_stats s on s.user_id=p.id
order by s.wins desc, win_rate desc, s.painted_cells desc;

grant select on public.global_leaderboard to anon, authenticated;
grant select, update on public.profiles to authenticated;
grant select, insert, update on public.player_stats to authenticated;
grant select, insert, update on public.weapon_usage to authenticated;
grant select, insert, update on public.friend_requests to authenticated;
grant select, insert, update on public.user_titles to authenticated;
grant select, insert, update on public.user_skins to authenticated;
grant select, insert, update on public.user_settings to authenticated;
