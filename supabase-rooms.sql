-- INK BATTLE ONLINE: Supabase room directory
-- Run after supabase-schema.sql. Safe to re-run.
create table if not exists public.game_rooms (
  room_code text primary key check (room_code ~ '^[A-Za-z0-9_-]{3,20}$'),
  host_user_id uuid not null references auth.users(id) on delete cascade,
  guest_user_id uuid references auth.users(id) on delete set null,
  host_peer_id text,
  duration_seconds integer not null default 180 check (duration_seconds in (60,180,300,600)),
  status text not null default 'waiting' check (status in ('waiting','playing','finished')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '2 hours'
);
alter table public.game_rooms enable row level security;
drop policy if exists "Room participants can read their rooms" on public.game_rooms;
create policy "Room participants can read their rooms"
on public.game_rooms for select to authenticated
using (host_user_id = auth.uid() or guest_user_id = auth.uid());

create or replace function public.create_game_room(p_room_code text, p_duration_seconds integer)
returns table(room_code text, status text)
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'ログインが必要です'; end if;
  if p_room_code !~ '^[A-Za-z0-9_-]{3,20}$' then raise exception '約束コードは英数字・_・-の3～20文字です'; end if;
  if p_duration_seconds not in (60,180,300,600) then raise exception '対戦時間が不正です'; end if;
  insert into public.game_rooms(room_code, host_user_id, duration_seconds)
  values (p_room_code, auth.uid(), p_duration_seconds);
  return query select p_room_code, 'waiting'::text;
end;
$$;

create or replace function public.set_game_room_peer(p_room_code text, p_peer_id text)
returns boolean
language plpgsql security definer set search_path = public
as $$
begin
  update public.game_rooms
  set host_peer_id = p_peer_id
  where room_code = p_room_code and host_user_id = auth.uid()
    and status = 'waiting' and expires_at > now();
  return found;
end;
$$;

create or replace function public.join_game_room(p_room_code text)
returns table(host_peer_id text, duration_seconds integer)
language plpgsql security definer set search_path = public
as $$
declare r public.game_rooms%rowtype;
begin
  if auth.uid() is null then raise exception 'ログインが必要です'; end if;
  select * into r from public.game_rooms
  where room_code = p_room_code and status = 'waiting'
    and guest_user_id is null and expires_at > now()
  for update;
  if not found then raise exception '部屋が見つからないか、満員・期限切れです'; end if;
  if r.host_user_id = auth.uid() then raise exception '自分の部屋には参加できません'; end if;
  if r.host_peer_id is null then raise exception 'ホストが接続準備中です。少し待って再試行してね'; end if;
  update public.game_rooms set guest_user_id = auth.uid()
  where room_code = p_room_code;
  return query select r.host_peer_id, r.duration_seconds;
end;
$$;

create or replace function public.start_game_room(p_room_code text)
returns boolean
language plpgsql security definer set search_path = public
as $$
begin
  update public.game_rooms set status = 'playing'
  where room_code = p_room_code and host_user_id = auth.uid()
    and guest_user_id is not null and status = 'waiting';
  return found;
end;
$$;

create or replace function public.finish_game_room(p_room_code text)
returns boolean
language plpgsql security definer set search_path = public
as $$
begin
  update public.game_rooms set status = 'finished'
  where room_code = p_room_code
    and (host_user_id = auth.uid() or guest_user_id = auth.uid())
    and status <> 'finished';
  return found;
end;
$$;

revoke all on function public.create_game_room(text,integer) from public;
revoke all on function public.set_game_room_peer(text,text) from public;
revoke all on function public.join_game_room(text) from public;
revoke all on function public.start_game_room(text) from public;
revoke all on function public.finish_game_room(text) from public;
grant execute on function public.create_game_room(text,integer) to authenticated;
grant execute on function public.set_game_room_peer(text,text) to authenticated;
grant execute on function public.join_game_room(text) to authenticated;
grant execute on function public.start_game_room(text) to authenticated;
grant execute on function public.finish_game_room(text) to authenticated;
