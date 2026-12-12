begin;
create table if not exists atg_private.calendar_preferences(member_id uuid primary key references atg_private.members(id),view text not null check(view in ('month','week','day','agenda')),updated_at timestamptz not null default now());
alter table atg_private.calendar_preferences enable row level security;
revoke all on atg_private.calendar_preferences from public,anon,authenticated;
create or replace function public.atg_calendar_view_preference(action_input text default 'get',view_input text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();result text;begin
if me is null then raise exception 'Member access required';end if;
if action_input='save' then
 if view_input is null or view_input not in ('month','week','day','agenda') then raise exception 'Choose Month, Week, Day or Agenda';end if;
 insert into atg_private.calendar_preferences(member_id,view)values(me,view_input)on conflict(member_id)do update set view=excluded.view,updated_at=now();
elsif action_input is distinct from 'get' then raise exception 'Unsupported calendar preference action';end if;
select p.view into result from atg_private.calendar_preferences p where p.member_id=me;return jsonb_build_object('view',coalesce(result,'month'));end $$;
revoke all on function public.atg_calendar_view_preference(text,text) from public,anon,authenticated;grant execute on function public.atg_calendar_view_preference(text,text) to authenticated;
notify pgrst,'reload schema';
commit;
