begin;
create or replace function atg_private.can_report_event_absence(event_input uuid)returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from atg_private.events e join atg_private.members m on m.id=atg_private.current_member_id()and m.active where e.id=event_input and e.cancelled_at is null and(m.board_member or(e.event_type='desk_meeting'and exists(select 1 from atg_private.desk_material_editors d where d.member_id=m.id and d.sector=atg_private.desk_key(e.desk_key)))))$$;
revoke all on function atg_private.can_report_event_absence(uuid)from public,anon,authenticated;
create or replace function public.atg_event_absence_workspace(event_input uuid)returns jsonb language plpgsql stable security definer set search_path='' as $$declare people jsonb;begin
if not atg_private.can_report_event_absence(event_input)then return jsonb_build_object('can_report',false,'members','[]'::jsonb);end if;
select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'full_name',m.full_name,'photo_url',m.photo_url,'class_year',m.class_year,'role',m.role,'attendance_status',a.status)order by m.full_name),'[]')into people from atg_private.calendar_participant_ids(event_input)r join atg_private.members m on m.id=r.member_id left join atg_private.attendance a on a.event_id=event_input and a.member_id=m.id;
return jsonb_build_object('can_report',true,'members',people);end $$;
create or replace function public.atg_report_event_absence(event_input uuid,member_input uuid,status_input text,notice_input boolean,note_input text)returns void language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();previous jsonb;own boolean:=false;head boolean:=false;begin
if not atg_private.can_report_event_absence(event_input)then raise exception 'Board or the respective sector head is required';end if;
if status_input is null or status_input not in('excused','unexcused')or length(trim(coalesce(note_input,'')))not between 5 and 2000 then raise exception 'Choose an absence status and include a brief reason';end if;
if not exists(select 1 from atg_private.calendar_participant_ids(event_input)where member_id=member_input)then raise exception 'Choose a member invited to this event';end if;
if status_input='unexcused'and exists(select 1 from atg_private.events where id=event_input and starts_at>now())then raise exception 'Unexcused absences can only be recorded after the meeting starts';end if;
perform 1 from atg_private.events where id=event_input for update;
select to_jsonb(a)into previous from atg_private.attendance a where a.event_id=event_input and a.member_id=member_input;
select r.own_pitch,r.bucket='sector_heads'into own,head from atg_private.session_roster(event_input)r where r.member_id=member_input;
insert into atg_private.attendance(event_id,member_id,status,notice_given,own_pitch,sector_head_at_event)values(event_input,member_input,status_input,notice_input,coalesce(own,false),coalesce(head,false))on conflict(event_id,member_id)do update set status=excluded.status,notice_given=excluded.notice_given,own_pitch=atg_private.attendance.own_pitch or excluded.own_pitch,sector_head_at_event=atg_private.attendance.sector_head_at_event or excluded.sector_head_at_event,recorded_at=now();
insert into atg_private.audit_log(actor_id,action,subject_id,details)values(me,'attendance.absence_reported',member_input,jsonb_build_object('event_id',event_input,'previous',previous,'status',status_input,'notice_given',notice_input,'reason',trim(note_input)));end $$;
revoke all on function public.atg_event_absence_workspace(uuid),public.atg_report_event_absence(uuid,uuid,text,boolean,text)from public,anon,authenticated;grant execute on function public.atg_event_absence_workspace(uuid),public.atg_report_event_absence(uuid,uuid,text,boolean,text)to authenticated;
notify pgrst,'reload schema';commit;
