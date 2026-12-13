
do $$declare a atg_private.coffee_assignments%rowtype;me_auth uuid;blocked boolean:=false;n int;begin
select * into a from atg_private.coffee_assignments where semester='Winter 2090'and student_confirmed_at is not null order by created_at limit 1;
select id into me_auth from auth.users where email=(select email from atg_private.members where id=a.student_id);perform set_config('request.jwt.claim.sub',me_auth::text,true);
perform public.atg_coffee_progress(a.id,'reached_out');if (select student_progress from atg_private.coffee_assignments where id=a.id)<>'reached_out' or (select student_confirmed_at from atg_private.coffee_assignments where id=a.id)is not null then raise exception 'Reached Out counted as completed';end if;
perform public.atg_coffee_progress(a.id,'scheduled');perform public.atg_coffee_progress(a.id,'completed');if (select host_confirmed_at from atg_private.coffee_assignments where id=a.id)is not null then raise exception 'Student completed host';end if;
perform public.atg_coffee_progress(a.id,'scheduled');perform public.atg_coffee_notice(a.id,'Scheduling conflict reported ahead of deadline.');if (select notice_status from atg_private.coffee_assignments where id=a.id)<>'approved' then raise exception 'Notice still needs Board review';end if;
begin perform public.atg_coffee_review(a.id,'denied','Must never be a Board decision.');exception when others then blocked:=true;end;if not blocked then raise exception 'Review workflow still active';end if;
perform atg_private.coffee_generate('Winter 2090',a.week_of+7);select count(*)into n from atg_private.coffee_assignments where semester='Winter 2090'and week_of=a.week_of+7;if n<>3 then raise exception 'Second week quota incorrect: %',n;end if;
if exists(select 1 from atg_private.notification_outbox o join atg_private.coffee_assignments x on o.payload->>'assignment_id'=x.id::text where x.semester='Winter 2090'and x.week_of=a.week_of+7 and o.available_at<((x.week_of::timestamp+interval '10 hours 30 minutes')at time zone 'America/Detroit'))then raise exception 'Future assignment email released early';end if;
if atg_private.coffee_generate('Winter 2090',a.week_of+7)<>0 then raise exception 'Second week was duplicated';end if;
end $$;
select 'PASS: progress, dual completion, automatic conflict notice, no Board review, two weeks, future email timing and duplicate prevention' verification;
