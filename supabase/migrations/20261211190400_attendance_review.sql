create or replace function public.atg_review_attendance_request(kind_input text,request_input uuid,decision_input text,note_input text default null)
returns void language plpgsql security definer set search_path='' as $$
declare actor uuid:=atg_private.require_board(); correction atg_private.attendance_corrections%rowtype; excuse atg_private.excuse_requests%rowtype; old_record atg_private.attendance%rowtype;
begin
 if decision_input not in ('approved','denied') or length(coalesce(note_input,''))>2000 then raise exception 'Invalid review';end if;
 if kind_input='absence' then
  select * into excuse from atg_private.excuse_requests where id=request_input for update;
  if not found or excuse.status<>'pending' then raise exception 'Request has already been reviewed';end if;
  perform public.atg_review_excuse(request_input,decision_input,note_input);
  if decision_input='approved' then
   select * into old_record from atg_private.attendance where member_id=excuse.member_id and event_id=excuse.event_id;
   if old_record.status is distinct from 'present' then perform public.atg_record_attendance(excuse.event_id,excuse.member_id,'excused',coalesce(old_record.notice_given,false) or excuse.submitted_at <= (select starts_at from atg_private.events where id=excuse.event_id),coalesce(old_record.own_pitch,false));end if;
  end if;
 elsif kind_input='correction' then
  select * into correction from atg_private.attendance_corrections where id=request_input for update;
  if not found or correction.status<>'pending' then raise exception 'Request has already been reviewed';end if;
  if decision_input='approved' then
   select * into old_record from atg_private.attendance where member_id=correction.member_id and event_id=correction.event_id;
   perform public.atg_record_attendance(correction.event_id,correction.member_id,correction.requested_status,old_record.notice_given,coalesce(old_record.own_pitch,false));
  end if;
  update atg_private.attendance_corrections set status=decision_input,reviewed_at=now(),reviewed_by=actor,decision_note=nullif(trim(coalesce(note_input,'')),'') where id=request_input;
  insert into atg_private.audit_log(actor_id,action,subject_id,details) values(actor,'attendance.correction.reviewed',correction.member_id,jsonb_build_object('request_id',request_input,'decision',decision_input,'note',note_input));
 else raise exception 'Invalid request type';end if;
end $$;
