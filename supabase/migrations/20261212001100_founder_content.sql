alter table academy.content_entries add column version bigint not null default 1 check (version > 0);

create function academy.bump_content_version() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.version := old.version + 1;
    return new;
end;
$$;
revoke all on function academy.bump_content_version() from public, anon, authenticated, service_role;
create trigger bump_content_version before update on academy.content_entries
    for each row execute function academy.bump_content_version();

create role tradecortex_founder_content_admin nologin noinherit nobypassrls;
grant tradecortex_founder_content_admin to postgres;
grant usage on schema academy, public to tradecortex_founder_content_admin;
grant execute on function academy.current_admission_founder(), academy.admission_timestamp(timestamptz)
    to tradecortex_founder_content_admin;
grant select (id, code) on academy.cohorts to tradecortex_founder_content_admin;
grant select (id, kind, slug, cohort_id, draft_revision_id, published_revision_id, published_at, version),
    insert (kind, slug, cohort_id),
    update (draft_revision_id, published_revision_id, published_at, published_by)
    on academy.content_entries to tradecortex_founder_content_admin;
grant select (id, entry_id, revision_no, title, body, attributes, created_at),
    insert (entry_id, revision_no, title, body, attributes, created_by)
    on academy.content_revisions to tradecortex_founder_content_admin;
grant select (cohort_id, phase, starts_on, ends_on), insert (cohort_id, phase, starts_on, ends_on),
    update (starts_on, ends_on) on academy.cohort_phases to tradecortex_founder_content_admin;
grant insert (actor_profile_id, actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_founder_content_admin;

create policy founder_content_cohorts on academy.cohorts for select to tradecortex_founder_content_admin
    using ((select academy.current_admission_founder()) is not null);
create policy founder_content_entries on academy.content_entries for all to tradecortex_founder_content_admin
    using ((select academy.current_admission_founder()) is not null)
    with check ((select academy.current_admission_founder()) is not null);
create policy founder_content_revisions on academy.content_revisions for all to tradecortex_founder_content_admin
    using ((select academy.current_admission_founder()) is not null)
    with check ((select academy.current_admission_founder()) is not null);
create policy founder_content_phases on academy.cohort_phases for all to tradecortex_founder_content_admin
    using ((select academy.current_admission_founder()) is not null)
    with check ((select academy.current_admission_founder()) is not null);
create policy founder_content_activity on academy.admin_activity for insert to tradecortex_founder_content_admin
    with check (actor_profile_id = (select academy.current_admission_founder()) and actor_kind = 'founder'
        and target_kind = 'content_entry' and action in ('content.created', 'content.draft_saved', 'content.published'));

create function academy.valid_tc_guide_video_url(p_url text) returns boolean
language sql immutable strict set search_path = '' as $$
    select p_url collate "C" ~ '^https://(((www|m)[.])?youtube[.]com/(watch[?]v=|shorts/)|youtu[.]be/)[A-Za-z0-9_-]{11}$';
$$;

create function academy.tc_content_attribute(p_kind text) returns text
language sql immutable strict set search_path = '' as $$
    select case p_kind when 'home' then 'youtubeVideoId' when 'founder' then 'photoAssetRef'
        when 'guide' then 'youtubeUrl' when 'cohort' then 'enquiryPath' end;
$$;

create function academy.tc_content_draft(p_kind text, p_value jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare
    draft jsonb;
    attributes jsonb;
    attribute_name text := academy.tc_content_attribute(p_kind);
    attribute_value text;
begin
    if jsonb_typeof(p_value) is distinct from 'object' then return null; end if;
    if p_value - array['title', 'body', 'youtubeVideoId', 'youtubeUrl', 'photoAssetRef', 'enquiryPath'] <> '{}'::jsonb
        or jsonb_typeof(p_value->'title') is distinct from 'string'
        or jsonb_typeof(p_value->'body') is distinct from 'string'
        or char_length(p_value->>'title') not between 1 and 160
        or p_value->>'title' !~ '[^[:space:]]'
        or char_length(p_value->>'body') > 20000 then
        return null;
    end if;

    draft := jsonb_strip_nulls(p_value);
    attributes := draft - array['title', 'body'];
    if attributes = '{}'::jsonb then return draft; end if;
    if attribute_name is null or attributes - attribute_name <> '{}'::jsonb
        or jsonb_typeof(attributes->attribute_name) is distinct from 'string' then
        return null;
    end if;

    attribute_value := attributes->>attribute_name;
    if (attribute_name = 'youtubeVideoId' and attribute_value collate "C" !~ '^[A-Za-z0-9_-]{11}$')
        or (attribute_name = 'youtubeUrl' and not academy.valid_tc_guide_video_url(attribute_value))
        or (attribute_name = 'photoAssetRef' and (char_length(attribute_value) not between 1 and 400
            or attribute_value !~ '[^[:space:]]' or attribute_value ~ '[[:cntrl:]]'))
        or (attribute_name = 'enquiryPath' and (char_length(attribute_value) > 512
            or left(attribute_value, 1) <> '/' or left(attribute_value, 2) = '//'
            or strpos(attribute_value, chr(92)) > 0 or attribute_value ~ '[[:cntrl:]]')) then
        return null;
    end if;
    return draft;
end;
$$;

create function academy.tc_content_revision_document(
    p_kind text, p_id uuid, p_created_at timestamptz, p_title text, p_body text, p_attributes jsonb
) returns jsonb language sql immutable strict set search_path = '' as $$
    select jsonb_build_object('id', p_id, 'createdAt', academy.admission_timestamp(p_created_at),
        'content', jsonb_build_object('title', p_title, 'body', p_body) ||
            coalesce((select jsonb_object_agg(attribute.key, attribute.value)
                from jsonb_each(p_attributes) as attribute
                where attribute.key = academy.tc_content_attribute(p_kind) and attribute.value <> 'null'::jsonb),
                '{}'::jsonb));
$$;

create function academy.tc_content_snapshot(p_id uuid, p_outcome text) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object('outcome', p_outcome, 'version', entry.version::text, 'entry', jsonb_build_object(
        'id', entry.id, 'kind', entry.kind, 'slug', entry.slug, 'cohortCode', cohort.code,
        'draft', academy.tc_content_revision_document(
            entry.kind, draft.id, draft.created_at, draft.title, draft.body, draft.attributes),
        'published', academy.tc_content_revision_document(
            entry.kind, published.id, published.created_at, published.title, published.body, published.attributes),
        'publishedAt', academy.admission_timestamp(entry.published_at)))
    from academy.content_entries as entry
    left join academy.cohorts as cohort on cohort.id = entry.cohort_id
    left join academy.content_revisions as draft on draft.entry_id = entry.id and draft.id = entry.draft_revision_id
    left join academy.content_revisions as published
        on published.entry_id = entry.id and published.id = entry.published_revision_id
    where entry.id = p_id;
$$;

create function academy.valid_tc_content_phase_dates(p_value jsonb) returns boolean
language plpgsql immutable set search_path = '' as $$
declare
    item jsonb;
    phases text[] := array[]::text[];
    phase_name text;
    phase_start date;
    phase_end date;
begin
    if jsonb_typeof(p_value) is distinct from 'array' then return false; end if;
    if jsonb_array_length(p_value) > 2 then return false; end if;

    for item in select value from jsonb_array_elements(p_value) loop
        if jsonb_typeof(item) is distinct from 'object' then return false; end if;
        if not (item ?& array['phase', 'startsOn', 'endsOn'])
            or item - array['phase', 'startsOn', 'endsOn'] <> '{}'::jsonb then
            return false;
        end if;
        phase_name := item->>'phase';
        if phase_name is null or phase_name not in ('teaching', 'guidance') or phase_name = any(phases)
            or jsonb_typeof(item->'startsOn') not in ('null', 'string')
            or jsonb_typeof(item->'endsOn') not in ('null', 'string')
            or item->>'startsOn' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
            or item->>'endsOn' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
            return false;
        end if;
        phase_start := (item->>'startsOn')::date;
        phase_end := (item->>'endsOn')::date;
        if phase_start > phase_end then return false; end if;
        phases := array_append(phases, phase_name);
    end loop;
    return true;
exception when datetime_field_overflow or invalid_datetime_format then
    return false;
end;
$$;

revoke all on function academy.valid_tc_guide_video_url(text), academy.tc_content_attribute(text),
    academy.tc_content_draft(text, jsonb), academy.tc_content_revision_document(text, uuid, timestamptz, text, text, jsonb),
    academy.tc_content_snapshot(uuid, text), academy.valid_tc_content_phase_dates(jsonb)
    from public, anon, authenticated, service_role;
grant execute on function academy.valid_tc_guide_video_url(text), academy.tc_content_attribute(text),
    academy.tc_content_draft(text, jsonb), academy.tc_content_revision_document(text, uuid, timestamptz, text, text, jsonb),
    academy.tc_content_snapshot(uuid, text), academy.valid_tc_content_phase_dates(jsonb) to tradecortex_founder_content_admin;

create function public.list_tc_admin_content(p_kind text, p_after_id uuid, p_limit integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    if (p_kind is not null and p_kind not in ('home', 'founder', 'guide', 'mentorship', 'cohort'))
        or p_limit is null or p_limit not between 1 and 50 then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    return (select jsonb_build_object('outcome', 'ok',
        'items', coalesce(jsonb_agg(academy.tc_content_snapshot(page.id, 'ok')->'entry' order by page.id)
            filter (where page.item_number <= p_limit), '[]'::jsonb),
        'nextId', case when count(*) > p_limit then max(page.id::text) filter (where page.item_number = p_limit) end)
    from (
        select entry.id, row_number() over (order by entry.id) as item_number
        from academy.content_entries as entry
        where (p_kind is null or entry.kind = p_kind) and (p_after_id is null or entry.id > p_after_id)
        order by entry.id limit p_limit + 1
    ) as page);
end;
$$;

create function public.read_tc_admin_content(p_entry_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_admission_founder() is null then raise insufficient_privilege; end if;
    return coalesce(academy.tc_content_snapshot(p_entry_id, 'ok'), jsonb_build_object('outcome', 'missing'));
end;
$$;

create function public.create_tc_admin_content(p_kind text, p_slug text, p_cohort_code text, p_draft jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    target_cohort uuid;
    draft jsonb;
    new_entry_id uuid;
    new_revision_id uuid;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_kind is null or p_kind not in ('home', 'founder', 'guide', 'mentorship', 'cohort')
        or p_slug is null or char_length(p_slug) > 100 or p_slug collate "C" !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
        or (p_kind in ('home', 'founder') and p_slug <> p_kind)
        or (p_kind = 'cohort') <> (p_cohort_code is not null) then
        return jsonb_build_object('outcome', 'invalid');
    end if;
    if p_cohort_code is not null then
        if p_cohort_code collate "C" !~ '^[A-Z0-9][A-Z0-9-]{1,23}$' then
            return jsonb_build_object('outcome', 'invalid');
        end if;
        select id into target_cohort from academy.cohorts where code = p_cohort_code;
        if not found then return jsonb_build_object('outcome', 'invalid'); end if;
    end if;
    draft := academy.tc_content_draft(p_kind, p_draft);
    if draft is null then return jsonb_build_object('outcome', 'invalid'); end if;

    insert into academy.content_entries (kind, slug, cohort_id)
    values (p_kind, p_slug, target_cohort) on conflict do nothing returning id into new_entry_id;
    if not found then return jsonb_build_object('outcome', 'conflict'); end if;
    insert into academy.content_revisions (entry_id, revision_no, title, body, attributes, created_by)
    values (new_entry_id, 1, draft->>'title', draft->>'body', draft - array['title', 'body'], founder)
    returning id into new_revision_id;
    update academy.content_entries set draft_revision_id = new_revision_id where id = new_entry_id;

    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id)
    values (founder, 'founder', 'content.created', 'content_entry', new_entry_id, new_revision_id);
    return academy.tc_content_snapshot(new_entry_id, 'created');
end;
$$;

create function public.save_tc_content_draft(p_entry_id uuid, p_version text, p_draft jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    selected record;
    previous record;
    draft jsonb;
    new_revision_id uuid;
begin
    if founder is null then raise insufficient_privilege; end if;
    select kind, draft_revision_id, version into selected from academy.content_entries
    where id = p_entry_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if p_version is distinct from selected.version::text then return jsonb_build_object('outcome', 'stale'); end if;
    draft := academy.tc_content_draft(selected.kind, p_draft);
    if draft is null then return jsonb_build_object('outcome', 'invalid'); end if;

    select title, body, attributes into previous from academy.content_revisions
    where entry_id = p_entry_id and id = selected.draft_revision_id;
    if found and (previous.title, previous.body, previous.attributes)
        is not distinct from (draft->>'title', draft->>'body', draft - array['title', 'body']) then
        return academy.tc_content_snapshot(p_entry_id, 'updated');
    end if;

    insert into academy.content_revisions (entry_id, revision_no, title, body, attributes, created_by)
    select p_entry_id, coalesce(max(revision_no), 0) + 1,
        draft->>'title', draft->>'body', draft - array['title', 'body'], founder
    from academy.content_revisions where entry_id = p_entry_id
    returning id into new_revision_id;
    update academy.content_entries set draft_revision_id = new_revision_id where id = p_entry_id;

    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id,
        previous_state, new_state)
    values (founder, 'founder', 'content.draft_saved', 'content_entry', p_entry_id, new_revision_id,
        selected.draft_revision_id::text, new_revision_id::text);
    return academy.tc_content_snapshot(p_entry_id, 'updated');
end;
$$;

create function public.publish_tc_content(p_entry_id uuid, p_version text, p_revision_id uuid, p_phase_dates jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_admission_founder();
    selected record;
    draft jsonb;
    phase_dates jsonb := coalesce(p_phase_dates, '[]'::jsonb);
    previous_dates jsonb;
    changed_dates jsonb;
begin
    if founder is null then raise insufficient_privilege; end if;
    select kind, cohort_id, draft_revision_id, published_revision_id, version into selected
    from academy.content_entries where id = p_entry_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if p_version is distinct from selected.version::text then return jsonb_build_object('outcome', 'stale'); end if;
    if p_revision_id is null or p_revision_id is distinct from selected.draft_revision_id then
        return jsonb_build_object('outcome', 'conflict');
    end if;

    select academy.tc_content_draft(selected.kind, attributes || jsonb_build_object('title', title, 'body', body))
    into draft from academy.content_revisions where entry_id = p_entry_id and id = p_revision_id;
    if draft is null or draft->>'body' !~ '[^[:space:]]'
        or (selected.kind = 'founder' and char_length(draft->>'title') > 120)
        or not academy.valid_tc_content_phase_dates(phase_dates)
        or (selected.kind <> 'cohort' and phase_dates <> '[]'::jsonb) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    select jsonb_agg(jsonb_build_object('phase', edit.phase, 'startsOn', old.starts_on, 'endsOn', old.ends_on)
            order by edit.phase),
        jsonb_agg(jsonb_build_object('phase', edit.phase, 'startsOn', edit."startsOn", 'endsOn', edit."endsOn")
            order by edit.phase)
    into previous_dates, changed_dates
    from jsonb_to_recordset(phase_dates) as edit(phase text, "startsOn" date, "endsOn" date)
    left join academy.cohort_phases as old on old.cohort_id = selected.cohort_id and old.phase = edit.phase
    where (old.starts_on, old.ends_on) is distinct from (edit."startsOn", edit."endsOn");

    if changed_dates is null and selected.published_revision_id = p_revision_id then
        return academy.tc_content_snapshot(p_entry_id, 'updated');
    end if;
    if changed_dates is not null then
        begin
            -- Remove old ranges for the edited phases before applying the final ranges together.
            update academy.cohort_phases as phase set starts_on = null, ends_on = null
            from jsonb_to_recordset(changed_dates) as edit(phase text)
            where phase.cohort_id = selected.cohort_id and phase.phase = edit.phase;
            insert into academy.cohort_phases (cohort_id, phase, starts_on, ends_on)
            select selected.cohort_id, edit.phase, edit."startsOn", edit."endsOn"
            from jsonb_to_recordset(changed_dates) as edit(phase text, "startsOn" date, "endsOn" date)
            on conflict (cohort_id, phase) do update set starts_on = excluded.starts_on, ends_on = excluded.ends_on;
        exception when exclusion_violation then
            return jsonb_build_object('outcome', 'conflict');
        end;
    end if;

    update academy.content_entries set published_revision_id = p_revision_id,
        published_at = clock_timestamp(), published_by = founder
    where id = p_entry_id;
    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, related_id,
        previous_state, new_state)
    values (founder, 'founder', 'content.published', 'content_entry', p_entry_id, p_revision_id,
        jsonb_build_object('revisionId', selected.published_revision_id, 'phaseDates', previous_dates)::text,
        jsonb_build_object('revisionId', p_revision_id, 'phaseDates', changed_dates)::text);
    return academy.tc_content_snapshot(p_entry_id, 'updated');
end;
$$;

grant create on schema public to tradecortex_founder_content_admin;
alter function public.list_tc_admin_content(text, uuid, integer) owner to tradecortex_founder_content_admin;
alter function public.read_tc_admin_content(uuid) owner to tradecortex_founder_content_admin;
alter function public.create_tc_admin_content(text, text, text, jsonb) owner to tradecortex_founder_content_admin;
alter function public.save_tc_content_draft(uuid, text, jsonb) owner to tradecortex_founder_content_admin;
alter function public.publish_tc_content(uuid, text, uuid, jsonb) owner to tradecortex_founder_content_admin;
revoke create on schema public from tradecortex_founder_content_admin;

revoke all on function public.list_tc_admin_content(text, uuid, integer), public.read_tc_admin_content(uuid),
    public.create_tc_admin_content(text, text, text, jsonb), public.save_tc_content_draft(uuid, text, jsonb),
    public.publish_tc_content(uuid, text, uuid, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.list_tc_admin_content(text, uuid, integer), public.read_tc_admin_content(uuid),
    public.create_tc_admin_content(text, text, text, jsonb), public.save_tc_content_draft(uuid, text, jsonb),
    public.publish_tc_content(uuid, text, uuid, jsonb) to authenticated;
