create role tradecortex_student_lesson_reader nologin noinherit nobypassrls;
grant tradecortex_student_lesson_reader to postgres;
grant usage on schema academy, public to tradecortex_student_lesson_reader;
grant execute on function academy.current_auth_subject(), academy.verified_auth_email(uuid),
    academy.admission_timestamp(timestamptz) to tradecortex_student_lesson_reader;

grant select (id, auth_user_id, email) on academy.profiles to tradecortex_student_lesson_reader;
grant select (id, code, time_zone) on academy.cohorts to tradecortex_student_lesson_reader;
grant select (id, profile_id, cohort_id, state, replay_state, replay_from, replay_until)
    on academy.enrolments to tradecortex_student_lesson_reader;
grant select (id, cohort_id, position, title, topic, starts_at, notes, materials, state, live_group_id)
    on academy.lessons to tradecortex_student_lesson_reader;
grant select (id, cohort_id, private_chat_ref, retired_at)
    on academy.telegram_class_groups to tradecortex_student_lesson_reader;
grant select (enrolment_id, class_group_id, state)
    on academy.telegram_memberships to tradecortex_student_lesson_reader;
grant select (lesson_id, class_group_id, message_id, topic_thread_id, post_url)
    on academy.lesson_replays to tradecortex_student_lesson_reader;

-- Every permitted lesson read is anchored to the verified identity on the current request.
create policy student_lesson_identity on academy.profiles for select to tradecortex_student_lesson_reader
    using (auth_user_id = (select academy.current_auth_subject())
        and email = (select academy.verified_auth_email(academy.current_auth_subject())));
create policy student_lesson_enrolment on academy.enrolments for select to tradecortex_student_lesson_reader
    using (state = 'active' and profile_id in (select id from academy.profiles));
create policy student_lesson_cohort on academy.cohorts for select to tradecortex_student_lesson_reader
    using (id in (select cohort_id from academy.enrolments));
create policy student_lesson_publication on academy.lessons for select to tradecortex_student_lesson_reader
    using (state = 'published' and cohort_id in (select id from academy.cohorts));
create policy student_lesson_group on academy.telegram_class_groups for select to tradecortex_student_lesson_reader
    using (retired_at is null and cohort_id in (select id from academy.cohorts));
create policy student_lesson_membership on academy.telegram_memberships for select to tradecortex_student_lesson_reader
    using (state = 'approved' and enrolment_id in (select id from academy.enrolments)
        and class_group_id in (select id from academy.telegram_class_groups));
create policy student_lesson_replay on academy.lesson_replays for select to tradecortex_student_lesson_reader
    using (lesson_id in (select id from academy.lessons)
        and class_group_id in (select id from academy.telegram_class_groups));

create function academy.student_lesson_page(p_cohort_id uuid, p_lesson_id uuid, p_after integer, p_limit integer)
returns table (
    id uuid, lesson_position integer, cohort_code text, time_zone text, title text, topic text, starts_at timestamptz,
    notes text, materials jsonb, join_status text, replay_status text, replay_location text
)
language sql stable set search_path = '' as $$
    with visible as (
        select lesson.id, lesson.position, lesson.cohort_id, cohort.code, cohort.time_zone, lesson.title, lesson.topic,
            lesson.starts_at, lesson.notes, lesson.materials, lesson.live_group_id, enrolment.id as enrolment_id,
            enrolment.replay_state, enrolment.replay_from, enrolment.replay_until
        from academy.lessons as lesson
        join academy.cohorts as cohort on cohort.id = lesson.cohort_id
        join academy.enrolments as enrolment on enrolment.cohort_id = lesson.cohort_id
        where (p_cohort_id is null or lesson.cohort_id = p_cohort_id)
          and (p_lesson_id is null or lesson.id = p_lesson_id)
          and (p_after is null or lesson.position > p_after)
        order by lesson.position
        limit p_limit
    )
    select visible.id, visible.position, visible.code, visible.time_zone, visible.title, visible.topic,
        visible.starts_at, visible.notes, visible.materials, case
            when live_group.id is null then 'pending'
            when live_member.enrolment_id is null then 'group_approval_required'
            else 'available'
        end, status.replay_status,
        case when status.replay_status = 'available' then replay.post_url end
    from visible
    left join academy.telegram_class_groups as live_group
        on live_group.id = visible.live_group_id and live_group.cohort_id = visible.cohort_id
    left join academy.telegram_memberships as live_member
        on live_member.enrolment_id = visible.enrolment_id and live_member.class_group_id = live_group.id
    left join academy.lesson_replays as replay on replay.lesson_id = visible.id
    left join academy.telegram_class_groups as replay_group
        on replay_group.id = replay.class_group_id and replay_group.cohort_id = visible.cohort_id
    left join academy.telegram_memberships as replay_member
        on replay_member.enrolment_id = visible.enrolment_id and replay_member.class_group_id = replay_group.id
    cross join lateral (
        select case
            when replay_group.id is null or replay.post_url is distinct from (
                'https://t.me/c/' || replay_group.private_chat_ref || '/'
                || coalesce(replay.topic_thread_id::text || '/', '') || replay.message_id::text
            ) then 'pending'
            when replay_member.enrolment_id is null then 'group_approval_required'
            when visible.replay_state not in ('time_limited', 'open_ended')
                or visible.replay_from > statement_timestamp()
                or (visible.replay_until is not null and statement_timestamp() >= visible.replay_until)
                then 'outside_access_period'
            else 'available'
        end as replay_status
    ) as status;
$$;
revoke all on function academy.student_lesson_page(uuid, uuid, integer, integer)
    from public, anon, authenticated, service_role;
grant execute on function academy.student_lesson_page(uuid, uuid, integer, integer)
    to tradecortex_student_lesson_reader;

create function public.list_tc_student_lessons(p_cohort_code text, p_after integer, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    cohort_id uuid;
begin
    if p_cohort_code is null or p_cohort_code !~ '^[A-Z0-9][A-Z0-9-]{1,23}$'
        or p_after < 0 or p_limit is null or p_limit not between 1 and 50 then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select id into cohort_id from academy.cohorts where code = p_cohort_code;
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;

    return (select jsonb_build_object('outcome', 'ok',
        'items', coalesce(jsonb_agg(jsonb_build_object(
            'id', page.id, 'title', page.title, 'topic', page.topic, 'startsAt', academy.admission_timestamp(page.starts_at),
            'replayStatus', page.replay_status
        ) order by page.lesson_position) filter (where page.item_number <= p_limit), '[]'::jsonb),
        'nextPosition', case when count(*) > p_limit then max(page.lesson_position) filter (where page.item_number <= p_limit) end
    ) from (
        select lesson.*, row_number() over (order by lesson.lesson_position) as item_number
        from academy.student_lesson_page(cohort_id, null, p_after, p_limit + 1) as lesson
    ) as page);
end;
$$;

create function public.read_tc_student_lesson(p_lesson_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'lesson', jsonb_build_object(
            'id', lesson.id, 'cohortCode', lesson.cohort_code, 'title', lesson.title, 'topic', lesson.topic,
            'startsAt', academy.admission_timestamp(lesson.starts_at), 'timeZone', lesson.time_zone,
            'notes', lesson.notes, 'materials', lesson.materials,
            'joinStatus', lesson.join_status, 'replayStatus', lesson.replay_status))
        from academy.student_lesson_page(null, p_lesson_id, null, 1) as lesson
        where p_lesson_id is not null
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

create function public.open_tc_student_replay(p_lesson_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', lesson.replay_status) || case
            when lesson.replay_status = 'available' then jsonb_build_object('location', lesson.replay_location)
            else '{}'::jsonb
        end
        from academy.student_lesson_page(null, p_lesson_id, null, 1) as lesson
        where p_lesson_id is not null
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

grant create on schema public to tradecortex_student_lesson_reader;
alter function public.list_tc_student_lessons(text, integer, integer) owner to tradecortex_student_lesson_reader;
alter function public.read_tc_student_lesson(uuid) owner to tradecortex_student_lesson_reader;
alter function public.open_tc_student_replay(uuid) owner to tradecortex_student_lesson_reader;
revoke create on schema public from tradecortex_student_lesson_reader;

revoke all on function public.list_tc_student_lessons(text, integer, integer), public.read_tc_student_lesson(uuid),
    public.open_tc_student_replay(uuid) from public, anon, authenticated, service_role;
grant execute on function public.list_tc_student_lessons(text, integer, integer), public.read_tc_student_lesson(uuid),
    public.open_tc_student_replay(uuid) to authenticated;
