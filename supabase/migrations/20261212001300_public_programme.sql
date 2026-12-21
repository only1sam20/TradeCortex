create role tradecortex_public_programme_reader nologin noinherit nobypassrls;
grant tradecortex_public_programme_reader to postgres;
grant usage on schema academy, public to tradecortex_public_programme_reader;
grant execute on function academy.admission_timestamp(timestamptz) to tradecortex_public_programme_reader;

grant select (id, code) on academy.cohorts to tradecortex_public_programme_reader;
grant select (id, kind, cohort_id, published_revision_id) on academy.content_entries to tradecortex_public_programme_reader;
grant select (id, entry_id, title, body, attributes) on academy.content_revisions to tradecortex_public_programme_reader;
grant select (cohort_id, phase, starts_on, ends_on) on academy.cohort_phases to tradecortex_public_programme_reader;
grant select (cohort_id, position, title, topic, starts_at, state, show_in_public_schedule)
    on academy.lessons to tradecortex_public_programme_reader;

create policy public_programme_cohort on academy.cohorts for select to tradecortex_public_programme_reader
    using (code = 'TC27');
create policy public_programme_entry on academy.content_entries for select to tradecortex_public_programme_reader
    using (kind = 'cohort' and published_revision_id is not null
        and exists (select 1 from academy.cohorts cohort where cohort.id = content_entries.cohort_id));
create policy public_programme_revision on academy.content_revisions for select to tradecortex_public_programme_reader
    using (char_length(title) between 1 and 160 and char_length(body) between 1 and 20000
        and exists (select 1 from academy.content_entries entry
            where entry.id = content_revisions.entry_id and entry.published_revision_id = content_revisions.id));
create policy public_programme_phase on academy.cohort_phases for select to tradecortex_public_programme_reader
    using (exists (select 1 from academy.content_entries entry where entry.cohort_id = cohort_phases.cohort_id));
create policy public_programme_lesson on academy.lessons for select to tradecortex_public_programme_reader
    using (state = 'published' and show_in_public_schedule
        and char_length(title) between 1 and 160 and char_length(topic) between 1 and 160
        and exists (select 1 from academy.content_entries entry where entry.cohort_id = lessons.cohort_id));

create function public.read_tc_public_programme(p_cohort_code text) returns jsonb
language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'programme', jsonb_build_object(
            'code', cohort.code, 'title', revision.title, 'body', revision.body, 'timeZone', 'Africa/Lagos',
            'phases', (
                select jsonb_agg(jsonb_build_object('phase', expected.phase, 'plannedMonths', 3,
                    'startsOn', actual.starts_on, 'endsOn', actual.ends_on) order by expected.position)
                from (values ('teaching', 1), ('guidance', 2)) as expected(phase, position)
                left join academy.cohort_phases actual on actual.cohort_id = cohort.id and actual.phase = expected.phase
            ),
            'schedule', (
                select coalesce(jsonb_agg(jsonb_build_object('title', lesson.title, 'topic', lesson.topic,
                    'startsAt', academy.admission_timestamp(lesson.starts_at)) order by lesson.position), '[]'::jsonb)
                from academy.lessons lesson where lesson.cohort_id = cohort.id
                    and lesson.state = 'published' and lesson.show_in_public_schedule
            ),
            'enquiryPath', case
                when jsonb_typeof(revision.attributes->'enquiryPath') = 'string'
                    and char_length(enquiry.path) between 1 and 512 and left(enquiry.path, 1) = '/'
                    and left(enquiry.path, 2) <> '//' and strpos(enquiry.path, chr(92)) = 0
                    and enquiry.path !~ '[[:cntrl:]]'
                then enquiry.path end
        ))
        from academy.cohorts cohort
        join academy.content_entries entry on entry.cohort_id = cohort.id and entry.kind = 'cohort'
        join academy.content_revisions revision on revision.entry_id = entry.id and revision.id = entry.published_revision_id
        cross join lateral (values (revision.attributes->>'enquiryPath')) as enquiry(path)
        where cohort.code = 'TC27' and cohort.code = p_cohort_code
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

grant create on schema public to tradecortex_public_programme_reader;
alter function public.read_tc_public_programme(text) owner to tradecortex_public_programme_reader;
revoke create on schema public from tradecortex_public_programme_reader;

revoke all on function public.read_tc_public_programme(text) from public, anon, authenticated, service_role;
grant execute on function public.read_tc_public_programme(text) to anon, authenticated;
