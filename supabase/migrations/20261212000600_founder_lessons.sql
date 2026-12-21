alter table academy.lessons add column version bigint not null default 1 check (version > 0);

create function academy.bump_lesson_version() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.version := old.version + 1;
    return new;
end;
$$;
revoke all on function academy.bump_lesson_version() from public, anon, authenticated, service_role;
create trigger bump_lesson_version before update on academy.lessons
    for each row execute function academy.bump_lesson_version();

create role tradecortex_founder_lesson_admin nologin noinherit nobypassrls;
grant tradecortex_founder_lesson_admin to postgres;
grant usage on schema academy, public to tradecortex_founder_lesson_admin;
grant execute on function academy.current_admission_founder(), academy.admission_timestamp(timestamptz)
    to tradecortex_founder_lesson_admin;
grant select (id, code) on academy.cohorts to tradecortex_founder_lesson_admin;
grant select (id, cohort_id, private_chat_ref, retired_at), update (retired_at)
    on academy.telegram_class_groups to tradecortex_founder_lesson_admin;
grant select (id, cohort_id, position, title, topic, starts_at, notes, materials, state, published_at,
    show_in_public_schedule, live_group_id, live_url, version),
    insert (cohort_id, position, title, topic, starts_at, notes, materials, state, published_at,
        show_in_public_schedule, live_group_id, live_url),
    update (position, title, topic, starts_at, notes, materials, state, published_at,
        show_in_public_schedule, live_group_id, live_url, version)
    on academy.lessons to tradecortex_founder_lesson_admin;
grant select (lesson_id, cohort_id, class_group_id, message_id, topic_thread_id, post_url, published_at),
    insert (lesson_id, cohort_id, class_group_id, message_id, topic_thread_id, post_url, published_at),
    update (class_group_id, message_id, topic_thread_id, post_url, published_at), delete
    on academy.lesson_replays to tradecortex_founder_lesson_admin;
grant insert (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_founder_lesson_admin;

create policy founder_lesson_cohorts on academy.cohorts for select to tradecortex_founder_lesson_admin
    using ((select academy.current_admission_founder()) is not null);
create policy founder_lesson_groups on academy.telegram_class_groups for select to tradecortex_founder_lesson_admin
    using ((select academy.current_admission_founder()) is not null);
create policy founder_lesson_group_lock on academy.telegram_class_groups for update to tradecortex_founder_lesson_admin
    using ((select academy.current_admission_founder()) is not null) with check (false);
create policy founder_lesson_rows on academy.lessons for all to tradecortex_founder_lesson_admin
    using ((select academy.current_admission_founder()) is not null)
    with check ((select academy.current_admission_founder()) is not null);
create policy founder_lesson_replays on academy.lesson_replays for all to tradecortex_founder_lesson_admin
    using ((select academy.current_admission_founder()) is not null)
    with check ((select academy.current_admission_founder()) is not null);
create policy founder_lesson_activity on academy.admin_activity for insert to tradecortex_founder_lesson_admin
    with check (actor_profile_id = (select academy.current_admission_founder()) and actor_kind = 'founder'
        and target_kind = 'lesson' and action in ('lesson.created', 'lesson.updated',
            'lesson_replay.published', 'lesson_replay.replaced', 'lesson_replay.withdrawn'));

-- Match only canonical private post paths. Check numeric IDs before storage so direct RPCs reject
-- overflows with the same outcome as other invalid destinations.
create function academy.founder_lesson_post(p_url text) returns text[]
language plpgsql immutable strict set search_path = '' as $$
declare
    post text[];
begin
    if char_length(p_url) > 2048 then return null; end if;
    post := regexp_match(p_url, '^https://t[.]me/c/([1-9][0-9]*)/([1-9][0-9]*)(?:/([1-9][0-9]*))?$');
    if post is null then return null; end if;
    perform post[2]::bigint, post[3]::bigint;
    return post;
exception when numeric_value_out_of_range then
    return null;
end;
$$;

create function academy.founder_lesson_edit(p_value jsonb, p_cohort_id uuid) returns academy.lessons
language plpgsql volatile set search_path = '' as $$
declare
    edit academy.lessons;
    fields text[] := array['title', 'topic', 'position', 'startsAt', 'notes', 'materials',
        'state', 'showInPublicSchedule', 'liveDestination'];
    material jsonb;
    live jsonb;
    chat_ref text;
    post text[];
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
        post := academy.founder_lesson_post(live->>'url');
        if post is null then return null; end if;
        edit.live_group_id := (live->>'groupId')::uuid;
        select private_chat_ref into chat_ref from academy.telegram_class_groups
        where id = edit.live_group_id and cohort_id = p_cohort_id and retired_at is null for share;
        if not found or chat_ref is distinct from post[1] then return null; end if;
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

create function academy.founder_lesson_snapshot(p_id uuid, p_outcome text) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object('outcome', p_outcome, 'version', lesson.version::text, 'lesson', jsonb_build_object(
        'id', lesson.id, 'cohortCode', cohort.code,
        'lesson', jsonb_build_object(
            'title', lesson.title, 'topic', lesson.topic, 'position', lesson.position,
            'startsAt', academy.admission_timestamp(lesson.starts_at), 'notes', lesson.notes, 'materials', lesson.materials,
            'state', lesson.state, 'showInPublicSchedule', lesson.show_in_public_schedule,
            'liveDestination', case when lesson.live_group_id is not null
                then jsonb_build_object('groupId', lesson.live_group_id, 'url', lesson.live_url) end),
        'replay', case when replay.lesson_id is not null
            then jsonb_build_object('postUrl', replay.post_url,
                'publishedAt', academy.admission_timestamp(replay.published_at)) end
    ))
    from academy.lessons as lesson
    join academy.cohorts as cohort on cohort.id = lesson.cohort_id
    left join academy.lesson_replays as replay on replay.lesson_id = lesson.id
    where lesson.id = p_id;
$$;

revoke all on function academy.founder_lesson_post(text), academy.founder_lesson_edit(jsonb, uuid),
    academy.founder_lesson_snapshot(uuid, text) from public, anon, authenticated, service_role;
grant execute on function academy.founder_lesson_post(text), academy.founder_lesson_edit(jsonb, uuid),
    academy.founder_lesson_snapshot(uuid, text) to tradecortex_founder_lesson_admin;

create function public.list_tc27_admin_lessons(p_cohort_code text, p_after integer, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
    target_cohort uuid;
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    if p_cohort_code is null or p_cohort_code !~ '^[A-Z0-9][A-Z0-9-]{1,23}$'
        or p_after < 0 or p_limit is null or p_limit not between 1 and 50 then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    select id into target_cohort from academy.cohorts where code = p_cohort_code;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;

    return (select jsonb_build_object('outcome', 'ok',
        'items', coalesce(jsonb_agg(academy.founder_lesson_snapshot(page.id, 'ok')->'lesson' order by page.position)
            filter (where page.item_number <= p_limit), '[]'::jsonb),
        'nextPosition', case when count(*) > p_limit then max(page.position) filter (where page.item_number <= p_limit) end)
    from (
        select lesson.id, lesson.position, row_number() over (order by lesson.position) as item_number
        from academy.lessons as lesson
        where lesson.cohort_id = target_cohort and (p_after is null or lesson.position > p_after)
        order by lesson.position limit p_limit + 1
    ) as page);
end;
$$;

create function public.read_tc27_admin_lesson(p_lesson_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    return coalesce(academy.founder_lesson_snapshot(p_lesson_id, 'ok'), jsonb_build_object('outcome', 'missing'));
end;
$$;

create function public.create_tc27_admin_lesson(p_cohort_code text, p_lesson jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    target_cohort uuid;
    edit academy.lessons;
    new_id uuid;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_cohort_code is null or p_cohort_code !~ '^[A-Z0-9][A-Z0-9-]{1,23}$' then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    select id into target_cohort from academy.cohorts where code = p_cohort_code;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    edit := academy.founder_lesson_edit(p_lesson, target_cohort);
    if edit.title is null then return jsonb_build_object('outcome', 'invalid'); end if;

    insert into academy.lessons (cohort_id, position, title, topic, starts_at, notes, materials, state,
        published_at, show_in_public_schedule, live_group_id, live_url)
    values (target_cohort, edit.position, edit.title, edit.topic, edit.starts_at, edit.notes, edit.materials, edit.state,
        case when edit.state = 'published' then clock_timestamp() end,
        edit.show_in_public_schedule, edit.live_group_id, edit.live_url)
    on conflict (cohort_id, position) do nothing returning id into new_id;
    if not found then return jsonb_build_object('outcome', 'conflict'); end if;

    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, new_state)
    values (founder, 'founder', 'lesson.created', 'lesson', new_id, edit.state);
    return academy.founder_lesson_snapshot(new_id, 'created');
end;
$$;

create function public.update_tc27_admin_lesson(p_lesson_id uuid, p_version text, p_lesson jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    before_edit record;
    edit academy.lessons;
begin
    if founder is null then raise insufficient_privilege; end if;
    select cohort_id, version, state into before_edit from academy.lessons where id = p_lesson_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if p_version is distinct from before_edit.version::text then return jsonb_build_object('outcome', 'stale'); end if;
    edit := academy.founder_lesson_edit(p_lesson, before_edit.cohort_id);
    if edit.title is null then return jsonb_build_object('outcome', 'invalid'); end if;

    begin
        update academy.lessons set position = edit.position, title = edit.title, topic = edit.topic,
            starts_at = edit.starts_at, notes = edit.notes, materials = edit.materials, state = edit.state,
            published_at = case when edit.state = 'published' then coalesce(published_at, clock_timestamp()) else published_at end,
            show_in_public_schedule = edit.show_in_public_schedule, live_group_id = edit.live_group_id, live_url = edit.live_url
        where id = p_lesson_id;
    exception when unique_violation then
        return jsonb_build_object('outcome', 'conflict');
    end;

    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, previous_state, new_state)
    values (founder, 'founder', 'lesson.updated', 'lesson', p_lesson_id, before_edit.state, edit.state);
    return academy.founder_lesson_snapshot(p_lesson_id, 'updated');
end;
$$;

create function public.publish_tc27_lesson_replay(p_lesson_id uuid, p_version text, p_post_url text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    selected record;
    post text[];
    target_group uuid;
    previous_group uuid;
begin
    if founder is null then raise insufficient_privilege; end if;
    select cohort_id, version, state into selected from academy.lessons where id = p_lesson_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if p_version is distinct from selected.version::text then return jsonb_build_object('outcome', 'stale'); end if;
    if selected.state <> 'published' then return jsonb_build_object('outcome', 'conflict'); end if;

    post := academy.founder_lesson_post(p_post_url);
    if post is null then return jsonb_build_object('outcome', 'invalid'); end if;
    select id into target_group from academy.telegram_class_groups
    where cohort_id = selected.cohort_id and retired_at is null and private_chat_ref = post[1] for share;
    if not found then return jsonb_build_object('outcome', 'invalid'); end if;

    select class_group_id into previous_group from academy.lesson_replays where lesson_id = p_lesson_id;
    insert into academy.lesson_replays (lesson_id, cohort_id, class_group_id, message_id, topic_thread_id, post_url, published_at)
    values (p_lesson_id, selected.cohort_id, target_group, coalesce(post[3], post[2])::bigint,
        case when post[3] is not null then post[2]::bigint end, p_post_url, clock_timestamp())
    on conflict (lesson_id) do update set class_group_id = excluded.class_group_id, message_id = excluded.message_id,
        topic_thread_id = excluded.topic_thread_id, post_url = excluded.post_url, published_at = excluded.published_at;
    update academy.lessons set version = version + 1 where id = p_lesson_id;

    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    values (founder, 'founder', case when previous_group is null then 'lesson_replay.published' else 'lesson_replay.replaced' end,
        'lesson', p_lesson_id, target_group, case when previous_group is not null then 'published' end, 'published');
    return academy.founder_lesson_snapshot(p_lesson_id, 'updated');
end;
$$;

create function public.withdraw_tc27_lesson_replay(p_lesson_id uuid, p_version text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    current_version bigint;
    previous_group uuid;
begin
    if founder is null then raise insufficient_privilege; end if;
    select version into current_version from academy.lessons where id = p_lesson_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if p_version is distinct from current_version::text then return jsonb_build_object('outcome', 'stale'); end if;

    delete from academy.lesson_replays where lesson_id = p_lesson_id returning class_group_id into previous_group;
    if found then
        update academy.lessons set version = version + 1 where id = p_lesson_id;
        insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
        values (founder, 'founder', 'lesson_replay.withdrawn', 'lesson', p_lesson_id, previous_group, 'published', 'withdrawn');
    end if;
    return academy.founder_lesson_snapshot(p_lesson_id, 'updated');
end;
$$;

grant create on schema public to tradecortex_founder_lesson_admin;
alter function public.list_tc27_admin_lessons(text, integer, integer) owner to tradecortex_founder_lesson_admin;
alter function public.read_tc27_admin_lesson(uuid) owner to tradecortex_founder_lesson_admin;
alter function public.create_tc27_admin_lesson(text, jsonb) owner to tradecortex_founder_lesson_admin;
alter function public.update_tc27_admin_lesson(uuid, text, jsonb) owner to tradecortex_founder_lesson_admin;
alter function public.publish_tc27_lesson_replay(uuid, text, text) owner to tradecortex_founder_lesson_admin;
alter function public.withdraw_tc27_lesson_replay(uuid, text) owner to tradecortex_founder_lesson_admin;
revoke create on schema public from tradecortex_founder_lesson_admin;

revoke all on function public.list_tc27_admin_lessons(text, integer, integer), public.read_tc27_admin_lesson(uuid),
    public.create_tc27_admin_lesson(text, jsonb), public.update_tc27_admin_lesson(uuid, text, jsonb),
    public.publish_tc27_lesson_replay(uuid, text, text), public.withdraw_tc27_lesson_replay(uuid, text)
    from public, anon, authenticated, service_role;
grant execute on function public.list_tc27_admin_lessons(text, integer, integer), public.read_tc27_admin_lesson(uuid),
    public.create_tc27_admin_lesson(text, jsonb), public.update_tc27_admin_lesson(uuid, text, jsonb),
    public.publish_tc27_lesson_replay(uuid, text, text), public.withdraw_tc27_lesson_replay(uuid, text)
    to authenticated;
