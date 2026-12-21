create role tradecortex_student_class_requester nologin noinherit nobypassrls;
grant tradecortex_student_class_requester to postgres;
grant usage on schema academy, public to tradecortex_student_class_requester;
grant execute on function academy.current_auth_subject(), academy.verified_auth_email(uuid)
    to tradecortex_student_class_requester;

grant select (id, auth_user_id, email) on academy.profiles to tradecortex_student_class_requester;
grant select (id, code) on academy.cohorts to tradecortex_student_class_requester;
grant select (id, profile_id, cohort_id, state), update (state)
    on academy.enrolments to tradecortex_student_class_requester;
grant select (id, cohort_id, join_request_url, retired_at), update (retired_at)
    on academy.telegram_class_groups to tradecortex_student_class_requester;
grant select (enrolment_id, class_group_id, state), insert (enrolment_id, class_group_id, cohort_id, state),
    update (state, changed_at, changed_by) on academy.telegram_memberships to tradecortex_student_class_requester;

create policy student_class_request_profile on academy.profiles for select to tradecortex_student_class_requester
    using (auth_user_id = (select academy.current_auth_subject())
        and email = (select academy.verified_auth_email(academy.current_auth_subject())));
create policy student_class_request_enrolment on academy.enrolments for select to tradecortex_student_class_requester
    using (state = 'active' and profile_id in (select id from academy.profiles));
create policy student_class_request_enrolment_lock on academy.enrolments for update to tradecortex_student_class_requester
    using (state = 'active' and profile_id in (select id from academy.profiles)) with check (false);
create policy student_class_request_cohort on academy.cohorts for select to tradecortex_student_class_requester
    using (id in (select cohort_id from academy.enrolments));
create policy student_class_request_group on academy.telegram_class_groups for select to tradecortex_student_class_requester
    using (retired_at is null and cohort_id in (select id from academy.cohorts));
create policy student_class_request_group_lock on academy.telegram_class_groups for update to tradecortex_student_class_requester
    using (retired_at is null and cohort_id in (select id from academy.cohorts)) with check (false);
create policy student_class_request_membership on academy.telegram_memberships for select to tradecortex_student_class_requester
    using (enrolment_id in (select id from academy.enrolments) and class_group_id in (select id from academy.telegram_class_groups));
create policy student_class_request_new on academy.telegram_memberships for insert to tradecortex_student_class_requester
    with check (enrolment_id in (select id from academy.enrolments) and class_group_id in (select id from academy.telegram_class_groups)
        and state = 'awaiting_approval' and changed_by is null);
create policy student_class_request_retry on academy.telegram_memberships for update to tradecortex_student_class_requester
    using (enrolment_id in (select id from academy.enrolments) and class_group_id in (select id from academy.telegram_class_groups))
    with check (enrolment_id in (select id from academy.enrolments) and class_group_id in (select id from academy.telegram_class_groups)
        and state = 'awaiting_approval' and changed_by is null);

create function academy.valid_tc_telegram_invite(p_url text) returns boolean
language sql immutable set search_path = '' as $$
    select coalesce(char_length(p_url) <= 2048
        and p_url ~ '^https://t[.]me/([+][0-9]*[A-Za-z_-][A-Za-z0-9_-]*|joinchat/[A-Za-z0-9_-]+)$', false);
$$;
revoke all on function academy.valid_tc_telegram_invite(text) from public, anon, authenticated, service_role;
grant execute on function academy.valid_tc_telegram_invite(text) to tradecortex_student_class_requester;

grant select (join_request_url) on academy.telegram_class_groups
    to tradecortex_founder_lesson_admin, tradecortex_student_lesson_reader;
grant execute on function academy.valid_tc_telegram_invite(text)
    to tradecortex_founder_lesson_admin, tradecortex_student_lesson_reader;
grant execute on function academy.founder_lesson_post(text) to tradecortex_student_lesson_reader;

create function academy.tc_live_destination_matches(p_url text, p_chat_ref text, p_invite text) returns boolean
language sql immutable set search_path = '' as $$
    select coalesce((academy.founder_lesson_post(p_url))[1] = p_chat_ref, false)
        or (academy.valid_tc_telegram_invite(p_url) and p_url is not distinct from p_invite);
$$;
revoke all on function academy.tc_live_destination_matches(text, text, text) from public, anon, authenticated, service_role;
grant execute on function academy.tc_live_destination_matches(text, text, text)
    to tradecortex_founder_lesson_admin, tradecortex_student_lesson_reader;

create or replace function academy.founder_lesson_edit(p_value jsonb, p_cohort_id uuid) returns academy.lessons
language plpgsql volatile set search_path = '' as $$
declare
    edit academy.lessons;
    fields text[] := array['title', 'topic', 'position', 'startsAt', 'notes', 'materials',
        'state', 'showInPublicSchedule', 'liveDestination'];
    material jsonb;
    live jsonb;
    chat_ref text;
    configured_invite text;
begin
    if jsonb_typeof(p_value) is distinct from 'object' then return null; end if;
    if not (p_value ?& fields) or p_value - fields <> '{}'::jsonb
        or jsonb_typeof(p_value->'title') <> 'string' or jsonb_typeof(p_value->'topic') <> 'string'
        or jsonb_typeof(p_value->'notes') <> 'string' or jsonb_typeof(p_value->'position') <> 'number'
        or jsonb_typeof(p_value->'startsAt') not in ('null', 'string') or jsonb_typeof(p_value->'materials') <> 'array'
        or jsonb_typeof(p_value->'state') <> 'string' or jsonb_typeof(p_value->'showInPublicSchedule') <> 'boolean'
        or jsonb_typeof(p_value->'liveDestination') not in ('null','object') then
        return null;
    end if;
    if char_length(p_value->>'title') not between 1 and 160 or btrim(p_value->>'title') = ''
        or char_length(p_value->>'topic') not between 1 and 160 or btrim(p_value->>'topic') = ''
        or char_length(p_value->>'notes') > 20000 or jsonb_array_length(p_value->'materials') > 30
        or p_value->>'state' not in ('draft', 'published', 'withdrawn')
        or (p_value->>'position')::numeric not between 1 and 2147483647
        or (p_value->>'position')::numeric <> trunc((p_value->>'position')::numeric)
        or (p_value->>'startsAt' is not null and p_value->>'startsAt' !~
            '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}([.][0-9]+)?Z$') then
        return null;
    end if;

    for material in select value from jsonb_array_elements(p_value->'materials') loop
        if jsonb_typeof(material) <> 'object' then return null; end if;
        if not (material ?& array['label', 'url']) or material - array['label', 'url'] <> '{}'::jsonb
            or jsonb_typeof(material->'label') <> 'string' or jsonb_typeof(material->'url') <> 'string'
            or char_length(material->>'label') not between 1 and 120 or btrim(material->>'label') = ''
            or char_length(material->>'url') not between 1 and 2048
            or material->>'url' !~ '^https://([[:alnum:]][[:alnum:].-]*|[[][0-9A-Fa-f:.]+[]])(:[0-9]{1,5})?([/?#][^[:space:][:cntrl:]]*)?$'
            or material->>'url' ~* '^https://t[.]me[.]?(:[0-9]{1,5})?/(c(/|$)|joinchat(/|$)|[+])'
            or strpos(material->>'url', chr(92)) > 0 then
            return null;
        end if;
    end loop;

    live := p_value->'liveDestination';
    if jsonb_typeof(live) = 'object' then
        if not (live ?& array['groupId', 'url']) or live - array['groupId', 'url'] <> '{}'::jsonb
            or jsonb_typeof(live->'groupId') <> 'string' or jsonb_typeof(live->'url') <> 'string'
            or live->>'groupId' !~ '^[a-fA-F0-9]{8}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{4}-[a-fA-F0-9]{12}$' then
            return null;
        end if;
        edit.live_group_id := (live->>'groupId')::uuid;
        select private_chat_ref, join_request_url into chat_ref, configured_invite from academy.telegram_class_groups
        where id = edit.live_group_id and cohort_id = p_cohort_id and retired_at is null for share;
        if not found or not academy.tc_live_destination_matches(live->>'url', chat_ref, configured_invite) then
            return null;
        end if;
        edit.live_url := live->>'url';
    end if;

    edit.title := p_value->>'title';
    edit.topic := p_value->>'topic';
    edit.position := (p_value->>'position')::numeric::integer;
    edit.starts_at := (p_value->>'startsAt')::timestamptz;
    edit.notes := p_value->>'notes';
    edit.materials := p_value->'materials';
    edit.state := p_value->>'state';
    edit.show_in_public_schedule := (p_value->>'showInPublicSchedule')::boolean;
    return edit;
exception when datetime_field_overflow or invalid_datetime_format or invalid_text_representation
    or numeric_value_out_of_range then
    return null;
end;
$$;


create function public.request_tc_student_class_join(p_cohort_code text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    enrolment record;
    class_group record;
    previous_state text;
begin
    -- Match the founder's lock order, including requests made before a membership row exists.
    select entry.id, entry.cohort_id into enrolment
    from academy.enrolments as entry
    join academy.cohorts as cohort on cohort.id = entry.cohort_id
    where cohort.code = p_cohort_code for update of entry;
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;

    select id, join_request_url into class_group
    from academy.telegram_class_groups where cohort_id = enrolment.cohort_id and retired_at is null for share;
    if not found then return jsonb_build_object('outcome', 'pending'); end if;

    select state into previous_state from academy.telegram_memberships
    where enrolment_id = enrolment.id and class_group_id = class_group.id for update;
    if previous_state = 'approved' then return jsonb_build_object('outcome', 'already_approved'); end if;
    if previous_state = 'removal_due' or not academy.valid_tc_telegram_invite(class_group.join_request_url) then
        return jsonb_build_object('outcome', 'pending');
    end if;

    if previous_state is null then
        insert into academy.telegram_memberships (enrolment_id, class_group_id, cohort_id, state)
        values (enrolment.id, class_group.id, enrolment.cohort_id, 'awaiting_approval');
    elsif previous_state = 'removed' then
        update academy.telegram_memberships
        set state = 'awaiting_approval', changed_at = clock_timestamp(), changed_by = null
        where enrolment_id = enrolment.id and class_group_id = class_group.id;
    end if;
    return jsonb_build_object('outcome', 'available', 'location', class_group.join_request_url);
end;
$$;

-- Resolve the private post only through the current student read scope.
grant select (live_url) on academy.lessons to tradecortex_student_lesson_reader;

create function academy.student_live_lesson_access(p_lesson_id uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
    selected record;
begin
    select lesson.live_url, class_group.private_chat_ref, class_group.join_request_url,
        membership.enrolment_id as approved_membership into selected
    from academy.lessons as lesson
    join academy.enrolments as enrolment on enrolment.cohort_id = lesson.cohort_id
    left join academy.telegram_class_groups as class_group
        on class_group.id = lesson.live_group_id and class_group.cohort_id = lesson.cohort_id and class_group.retired_at is null
    left join academy.telegram_memberships as membership
        on membership.enrolment_id = enrolment.id and membership.class_group_id = class_group.id and membership.state = 'approved'
    where lesson.id = p_lesson_id;
    if not found then return jsonb_build_object('outcome', 'unavailable'); end if;

    if not academy.tc_live_destination_matches(selected.live_url, selected.private_chat_ref, selected.join_request_url) then
        return jsonb_build_object('outcome', 'pending');
    end if;
    if selected.approved_membership is null then
        return jsonb_build_object('outcome', 'group_approval_required');
    end if;
    return jsonb_build_object('outcome', 'available', 'location', selected.live_url);
end;
$$;

revoke all on function academy.student_live_lesson_access(uuid) from public, anon, authenticated, service_role;
grant execute on function academy.student_live_lesson_access(uuid) to tradecortex_student_lesson_reader;

create function public.open_tc_student_live_lesson(p_lesson_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
    select academy.student_live_lesson_access(p_lesson_id);
$$;

create or replace function public.read_tc_student_lesson(p_lesson_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'lesson', jsonb_build_object(
            'id', lesson.id, 'cohortCode', lesson.cohort_code, 'title', lesson.title, 'topic', lesson.topic,
            'startsAt', academy.admission_timestamp(lesson.starts_at), 'timeZone', lesson.time_zone,
            'notes', lesson.notes, 'materials', lesson.materials, 'replayStatus', lesson.replay_status,
            'joinStatus', case academy.student_live_lesson_access(lesson.id)->>'outcome'
                when 'available' then 'available'
                when 'group_approval_required' then 'group_approval_required'
                else 'pending'
            end))
        from academy.student_lesson_page(null, p_lesson_id, null, 1) as lesson
        where p_lesson_id is not null
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

grant create on schema public to tradecortex_student_class_requester, tradecortex_student_lesson_reader;
alter function public.request_tc_student_class_join(text) owner to tradecortex_student_class_requester;
alter function public.open_tc_student_live_lesson(uuid) owner to tradecortex_student_lesson_reader;
revoke create on schema public from tradecortex_student_class_requester, tradecortex_student_lesson_reader;

revoke all on function public.request_tc_student_class_join(text), public.open_tc_student_live_lesson(uuid)
    from public, anon, authenticated, service_role;
grant execute on function public.request_tc_student_class_join(text), public.open_tc_student_live_lesson(uuid)
    to authenticated;
