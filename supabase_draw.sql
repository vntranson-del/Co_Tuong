-- Chạy SAU supabase_ready_chat.sql. Thêm: cầu hòa khi đang chơi online.
-- Mỗi bên chỉ được cầu hòa 1 lần cho mỗi nước đi của mình; lời cầu hòa hết hạn sau 30 giây;
-- đi quân thì lời cầu hòa tự xóa. Đồng hồ vẫn chạy trong lúc chờ trả lời.

alter table public.games
  add column if not exists draw_from    text,
  add column if not exists draw_expires timestamptz,
  add column if not exists draw_mc_r    int not null default -1,
  add column if not exists draw_mc_b    int not null default -1;

create or replace function public.games_clear_draw()
returns trigger language plpgsql set search_path = ''
as $$
begin
  if new.move_count is distinct from old.move_count or new.status is distinct from old.status then
    new.draw_from := null; new.draw_expires := null;
  end if;
  return new;
end;
$$;
drop trigger if exists games_clear_draw on public.games;
create trigger games_clear_draw before update on public.games
  for each row execute function public.games_clear_draw();

create or replace function public.game_draw_request(p_game uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare g public.games; me text;
begin
  g := public.game_lock(p_game);
  if g.status <> 'playing' then raise exception 'Ván chưa chơi hoặc đã kết thúc'; end if;
  me := case when g.red_id = auth.uid() then 'r' else 'b' end;
  if g.undo_from is not null then raise exception 'Đang chờ trả lời xin đi lại'; end if;
  if g.draw_from is not null and clock_timestamp() <= g.draw_expires then
    raise exception 'Đang có lời cầu hòa chưa được trả lời';
  end if;
  if g.move_count < 2 then raise exception 'Hãy đi vài nước rồi mới cầu hòa'; end if;
  if g.move_count <= (case when me = 'r' then g.draw_mc_r else g.draw_mc_b end) then
    raise exception 'Bạn đã cầu hòa rồi, hãy đi một nước nữa rồi cầu hòa lại';
  end if;
  update public.games set
    draw_from = me, draw_expires = clock_timestamp() + interval '30 seconds',
    draw_mc_r = case when me = 'r' then move_count else draw_mc_r end,
    draw_mc_b = case when me = 'b' then move_count else draw_mc_b end,
    version = version + 1, updated_at = clock_timestamp()
  where id = g.id returning * into g;
  return public.game_json(g);
end;
$$;

create or replace function public.game_draw_respond(p_game uuid, accept boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare g public.games; me text;
begin
  g := public.game_lock(p_game);
  me := case when g.red_id = auth.uid() then 'r' else 'b' end;
  if g.status <> 'playing' or g.draw_from is null or g.draw_from = me
     or clock_timestamp() > g.draw_expires then
    return public.game_json(g);
  end if;
  if accept is true then
    update public.games set status = 'finished', winner = null,
      end_reason = 'Hai bên đồng ý hòa cờ.',
      undo_from = null, undo_expires = null, undo_remaining = null,
      version = version + 1, updated_at = clock_timestamp()
    where id = g.id returning * into g;
  else
    update public.games set draw_from = null, draw_expires = null,
      version = version + 1, updated_at = clock_timestamp()
    where id = g.id returning * into g;
  end if;
  return public.game_json(g);
end;
$$;

revoke execute on function public.game_draw_request(uuid), public.game_draw_respond(uuid,boolean)
  from public, anon, authenticated;
grant execute on function public.game_draw_request(uuid), public.game_draw_respond(uuid,boolean)
  to authenticated;
