begin;
create or replace function public.atg_directory_profiles() returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(q) order by q.full_name),'[]'::jsonb) from(select m.id,m.full_name,m.role,m.class_year,m.board_member,m.directory_email as email,case when m.show_phone then m.phone else null end as phone,m.major,m.photo_url,m.linkedin_url from atg_private.members m where atg_private.current_member_id() is not null and m.active and m.class_year between 2027 and 2030) q
$$;
create or replace function public.atg_calendar_events(start_range timestamptz,end_range timestamptz) returns jsonb language sql stable security definer set search_path='' as $$
select coalesce(jsonb_agg(to_jsonb(q) order by q.starts_at),'[]'::jsonb) from(select visible.*,e.pitch_id,e.education_track,p.title as pitch_title from public.atg_events(start_range,end_range) visible join atg_private.events e on e.id=visible.id left join atg_private.pitches p on p.id=e.pitch_id) q
$$;
revoke all on function public.atg_directory_profiles(),public.atg_calendar_events(timestamptz,timestamptz) from public,anon;
grant execute on function public.atg_directory_profiles(),public.atg_calendar_events(timestamptz,timestamptz) to authenticated;
commit;
