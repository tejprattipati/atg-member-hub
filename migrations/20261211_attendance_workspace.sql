begin;
create table if not exists atg_private.attendance_corrections(
 id uuid primary key default gen_random_uuid(),member_id uuid not null references atg_private.members(id),
 event_id uuid not null references atg_private.events(id),requested_status text not null check(requested_status in ('present','excused','unexcused')),
 reason text not null check(length(reason) between 5 and 2000),status text not null default 'pending' check(status in ('pending','approved','denied')),
 submitted_at timestamptz not null default now(),reviewed_at timestamptz,reviewed_by uuid references atg_private.members(id),decision_note text
);
create unique index if not exists attendance_corrections_pending on atg_private.attendance_corrections(member_id,event_id) where status='pending';
alter table atg_private.attendance_corrections enable row level security;
revoke all on atg_private.attendance_corrections from public,anon,authenticated;

create or replace function public.atg_attendance_workspace(semester_input text,member_input uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); target uuid; viewer atg_private.members%rowtype; person atg_private.members%rowtype; result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 select * into viewer from atg_private.members where id=me;
 target:=coalesce(member_input,me);
 if target<>me and not viewer.board_member then raise exception 'Board access required';end if;
 select * into person from atg_private.members where id=target and active;
 if not found then raise exception 'Member not found';end if;
 select jsonb_build_object('member',jsonb_build_object('id',person.id,'name',person.full_name),
 'events',coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'event_type',e.event_type,'starts_at',e.starts_at,'ends_at',e.ends_at,'location',e.location,'required',e.required,'status',a.status,'notice_given',a.notice_given,'own_pitch',a.own_pitch,'recorded_at',a.recorded_at) order by e.starts_at),'[]'::jsonb)) into result
 from atg_private.events e left join atg_private.attendance a on a.event_id=e.id and a.member_id=target
 where e.semester=semester_input and (a.id is not null or e.audience='all' or person.board_member or (e.audience='sector_heads' and (person.sector_head or exists(select 1 from atg_private.member_terms t where t.member_id=target and t.semester=e.semester and t.sector_head))) or (e.audience='freshmen' and exists(select 1 from atg_private.member_terms t where t.member_id=target and t.semester=e.semester and t.standing='freshman')));
 return result;
end $$;

create or replace function public.atg_request_attendance_correction(event_input uuid,status_input text,reason_input text)
returns uuid language plpgsql security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); request_id uuid;
begin
 if me is null then raise exception 'Member access required';end if;
 if status_input not in ('present','excused','unexcused') or length(trim(coalesce(reason_input,''))) not between 5 and 2000 then raise exception 'Check the requested status and explanation';end if;
 if not exists(select 1 from atg_private.events e join atg_private.members m on m.id=me where e.id=event_input and e.starts_at<=now() and (exists(select 1 from atg_private.attendance a where a.member_id=me and a.event_id=e.id) or e.audience='all' or m.board_member or (e.audience='sector_heads' and (m.sector_head or exists(select 1 from atg_private.member_terms t where t.member_id=me and t.semester=e.semester and t.sector_head))) or (e.audience='freshmen' and exists(select 1 from atg_private.member_terms t where t.member_id=me and t.semester=e.semester and t.standing='freshman')))) then raise exception 'Meeting is unavailable';end if;
 insert into atg_private.attendance_corrections(member_id,event_id,requested_status,reason) values(me,event_input,status_input,trim(reason_input)) returning id into request_id;
 return request_id;
exception when unique_violation then raise exception 'You already have a pending report for this meeting';
end $$;

create or replace function public.atg_attendance_requests(board_view boolean default false,semester_input text default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id(); result jsonb;
begin
 if me is null then raise exception 'Member access required';end if;
 if board_view then perform atg_private.require_board();end if;
 select coalesce(jsonb_agg(to_jsonb(q) order by q.submitted_at desc),'[]'::jsonb) into result from (
 select r.id,'absence'::text as kind,r.member_id,m.full_name as member_name,e.id as event_id,e.title,e.starts_at,e.event_type,r.reason,r.status,r.submitted_at,r.decision_note,null::text as requested_status
 from atg_private.excuse_requests r join atg_private.events e on e.id=r.event_id join atg_private.members m on m.id=r.member_id
 where (board_view or r.member_id=me) and (semester_input is null or e.semester=semester_input)
 union all
 select r.id,'correction',r.member_id,m.full_name,e.id,e.title,e.starts_at,e.event_type,r.reason,r.status,r.submitted_at,r.decision_note,r.requested_status
 from atg_private.attendance_corrections r join atg_private.events e on e.id=r.event_id join atg_private.members m on m.id=r.member_id
 where (board_view or r.member_id=me) and (semester_input is null or e.semester=semester_input)
 ) q;return result;
end $$;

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
   if old_record.status is distinct from 'present' then perform public.atg_record_attendance(excuse.event_id,excuse.member_id,'excused',true,coalesce(old_record.own_pitch,false));end if;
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
revoke all on function public.atg_attendance_workspace(text,uuid) from public,anon;
revoke all on function public.atg_request_attendance_correction(uuid,text,text) from public,anon;
revoke all on function public.atg_attendance_requests(boolean,text) from public,anon;
revoke all on function public.atg_review_attendance_request(text,uuid,text,text) from public,anon;
grant execute on function public.atg_attendance_workspace(text,uuid),public.atg_request_attendance_correction(uuid,text,text),public.atg_attendance_requests(boolean,text),public.atg_review_attendance_request(text,uuid,text,text) to authenticated;
commit;
