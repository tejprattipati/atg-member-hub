begin;
create or replace function public.atg_record_attendance(event_input uuid,member_input uuid,status_input text,notice_input boolean,own_pitch_input boolean) returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board();previous jsonb;own boolean;head boolean;begin
if status_input not in ('present','excused','unexcused','pending') then raise exception 'Invalid attendance status';end if;
select r.own_pitch,r.bucket='sector_heads' into own,head from atg_private.session_roster(event_input) r where r.member_id=member_input;if not found then raise exception 'Member is not on this session roster';end if;
select to_jsonb(a) into previous from atg_private.attendance a where a.event_id=event_input and a.member_id=member_input;
insert into atg_private.attendance(event_id,member_id,status,notice_given,own_pitch,sector_head_at_event) values(event_input,member_input,status_input,notice_input,own,head)
on conflict(event_id,member_id) do update set status=excluded.status,notice_given=excluded.notice_given,own_pitch=atg_private.attendance.own_pitch or excluded.own_pitch,sector_head_at_event=atg_private.attendance.sector_head_at_event or excluded.sector_head_at_event,recorded_at=now();
insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'attendance.recorded',member_input,jsonb_build_object('event_id',event_input,'previous',previous,'status',status_input,'notice_given',notice_input,'own_pitch',own));end $$;
commit;
