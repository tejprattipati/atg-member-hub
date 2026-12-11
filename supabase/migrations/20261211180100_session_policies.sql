begin;
create or replace function public.atg_board_create_pitch_v2(title_input text,ticker_input text,sector_input text,date_input date,status_input text,members_input jsonb,semester_input text,deck_input text,model_input text) returns uuid language plpgsql security definer set search_path='' as $$
declare result_id uuid;begin perform atg_private.require_board();result_id:=public.atg_board_create_pitch(title_input,ticker_input,sector_input,date_input,status_input,null,deck_input,model_input);perform public.atg_assign_pitch_team(result_id,members_input,semester_input);return result_id;end $$;
revoke all on function public.atg_board_create_pitch_v2(text,text,text,date,text,jsonb,text,text,text) from public,anon;
grant execute on function public.atg_board_create_pitch_v2(text,text,text,date,text,jsonb,text,text,text) to authenticated;

create or replace function public.atg_events(start_range timestamptz,end_range timestamptz) returns table(id uuid,title text,event_type text,starts_at timestamptz,ends_at timestamptz,location text,required boolean) language sql stable security definer set search_path='' as $$
select e.id,e.title,e.event_type,e.starts_at,e.ends_at,e.location,e.required from atg_private.events e join atg_private.members m on m.id=atg_private.current_member_id() where end_range>start_range and end_range<=start_range+interval '100 days' and e.starts_at>=start_range and e.starts_at<end_range and (m.board_member or case when e.event_type='education' then atg_private.standing_for(m.id,e.semester)=case when e.education_track='prodev' then 'sophomore' else 'freshman' end else e.audience='all' or (e.audience='sector_heads' and m.sector_head) or (e.audience='freshmen' and atg_private.standing_for(m.id,e.semester)='freshman') end) order by e.starts_at
$$;
create or replace function public.atg_my_attendance(requested_semester text) returns table(event_id uuid,title text,event_type text,starts_at timestamptz,status text,notice_given boolean,own_pitch boolean) language sql stable security definer set search_path='' as $$
select e.id,e.title,e.event_type,e.starts_at,a.status,a.notice_given,r.own_pitch from atg_private.attendance a join atg_private.events e on e.id=a.event_id join lateral atg_private.session_roster(e.id) r on r.member_id=a.member_id where a.member_id=atg_private.current_member_id() and e.semester=requested_semester order by e.starts_at
$$;
create or replace function atg_private.attendance_policy(member_input uuid,semester_input text) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare standing text:=atg_private.standing_for(member_input,semester_input);r record;exc int:=0;unexc int:=0;strikes int:=0;head_exc int:=0;head_strikes int:=0;unexc_limit int:=case when standing='sophomore' then 3 else 2 end;
begin
 if standing is null or standing not in ('freshman','sophomore') then return jsonb_build_object('tracked',false);end if;
 for r in select a.status,a.notice_given,e.event_type,coalesce(a.own_pitch,roster.own_pitch) as own_pitch,roster.bucket from atg_private.attendance a join atg_private.events e on e.id=a.event_id join lateral atg_private.session_roster(e.id) roster on roster.member_id=a.member_id where a.member_id=member_input and e.semester=semester_input and e.starts_at<=now() and a.status in ('present','excused','unexcused') order by e.starts_at,e.id loop
 if r.status='present' then continue;end if;
 if r.status='excused' then exc:=exc+1;else unexc:=unexc+1;end if;
 if (standing='freshman' and r.own_pitch and r.notice_given is false) or (r.status='excused' and exc>2) or (r.status='unexcused' and unexc>unexc_limit) then strikes:=strikes+1;end if;
 if r.bucket='sector_heads' and r.event_type='general' then
 if r.status='excused' then head_exc:=head_exc+1;end if;
 if (r.notice_given is false) or (r.status='excused' and head_exc>2) then head_strikes:=head_strikes+1;end if;
 end if;
 end loop;
 select strikes+count(*) filter(where category='membership'),head_strikes+count(*) filter(where category='sector_head') into strikes,head_strikes from atg_private.manual_strikes where member_id=member_input and semester=semester_input;
 return jsonb_build_object('tracked',true,'excused_limit',2,'unexcused_limit',unexc_limit,'excused_absences',exc,'unexcused_absences',unexc,'membership_strikes',strikes,'sector_head_strikes',head_strikes,'membership_review_required',strikes>=3,'sector_head_review_required',head_strikes>=2);
end $$;
revoke all on function atg_private.attendance_policy(uuid,text) from public,anon,authenticated;
create or replace function public.atg_attendance_workspace(semester_input text,member_input uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare me uuid:=atg_private.current_member_id();target uuid:=coalesce(member_input,me);result jsonb;standing text;
begin
 if me is null then raise exception 'Member access required';end if;
 if target<>me then perform atg_private.require_board();end if;
 if not exists(select 1 from atg_private.members where id=target and active) then raise exception 'Member not found';end if;
 standing:=atg_private.standing_for(target,semester_input);
 select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'title',e.title,'event_type',e.event_type,'education_track',e.education_track,'pitch_id',e.pitch_id,'pitch_title',p.title,'starts_at',e.starts_at,'ends_at',e.ends_at,'location',e.location,'required',e.required,'status',a.status,'notice_given',a.notice_given,'own_pitch',coalesce(a.own_pitch,r.own_pitch),'bucket',r.bucket,'recorded_at',a.recorded_at) order by e.starts_at),'[]'::jsonb) into result from atg_private.events e join lateral atg_private.session_roster(e.id) r on r.member_id=target left join atg_private.attendance a on a.event_id=e.id and a.member_id=target left join atg_private.pitches p on p.id=e.pitch_id where e.semester=semester_input;
 return jsonb_build_object('member',jsonb_build_object('id',target,'standing',standing),'tracked',coalesce(standing in ('freshman','sophomore'),false),'events',result,'policy',atg_private.attendance_policy(target,semester_input));
end $$;


commit;
