-- Chạy SAU supabase_draw.sql. Thêm: người xem vào xem ván đang chơi (chỉ xem, không đi quân, không nhắn tin).
-- Người xem phải là tài khoản đã được duyệt.

create or replace function public.game_lobby()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare uid uuid := auth.uid(); x uuid; mine uuid; rooms jsonb; live jsonb;
begin
  if not public.is_approved() then raise exception 'Tài khoản chưa được phê duyệt'; end if;
  for x in select id from public.games where status in ('playing','ready') and (red_id = uid or black_id = uid) loop
    perform public.game_lock(x);
  end loop;
  select id into mine from public.games
   where (status in ('playing','ready') and (red_id = uid or black_id = uid))
      or (status = 'waiting' and host_id = uid and updated_at > clock_timestamp() - interval '120 seconds')
   order by created_at desc limit 1;
  select coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) into rooms from (
    select g.id, p.display_name as host_name,
           case when g.red_id is null then 'r' else 'b' end as open_side
      from public.games g join public.profiles p on p.id = g.host_id
     where g.status = 'waiting' and g.host_id <> uid and p.status = 'approved'
       and g.updated_at > clock_timestamp() - interval '120 seconds'
     order by g.created_at desc limit 50
  ) t;
  select coalesce(jsonb_agg(row_to_json(t)), '[]'::jsonb) into live from (
    select g.id, g.red_name, g.black_name, g.move_count
      from public.games g
     where g.status = 'playing' and g.red_id <> uid and g.black_id <> uid
       and (g.undo_from is not null or g.deadline > clock_timestamp() - interval '15 seconds')
     order by g.updated_at desc limit 30
  ) t;
  return jsonb_build_object('mine', mine, 'rooms', rooms, 'live', live);
end;
$$;

create or replace function public.game_watch(p_game uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare g public.games;
begin
  if not public.is_approved() then raise exception 'Tài khoản chưa được phê duyệt'; end if;
  select * into g from public.games where id = p_game;
  if not found
     or g.status not in ('playing','finished')
     or (g.status = 'finished' and g.updated_at < clock_timestamp() - interval '10 minutes')
     or (g.status = 'playing' and g.undo_from is null and g.deadline < clock_timestamp() - interval '15 seconds') then
    raise exception 'Ván này không còn để xem';
  end if;
  return public.game_json(g);
end;
$$;

revoke execute on function public.game_watch(uuid) from public, anon, authenticated;
grant execute on function public.game_watch(uuid) to authenticated;
