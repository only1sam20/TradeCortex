create role tradecortex_public_mentorship_reader nologin noinherit nobypassrls;
grant tradecortex_public_mentorship_reader to postgres;
grant usage on schema academy, public to tradecortex_public_mentorship_reader;

grant select (id, kind, slug, published_revision_id)
    on academy.content_entries to tradecortex_public_mentorship_reader;
grant select (id, entry_id, title, body)
    on academy.content_revisions to tradecortex_public_mentorship_reader;

create policy public_mentorship_entry on academy.content_entries for select to tradecortex_public_mentorship_reader
    using (kind = 'mentorship' and published_revision_id is not null
        and char_length(slug) between 1 and 100 and slug collate "C" ~ '^[a-z0-9]+(-[a-z0-9]+)*$');
create policy public_mentorship_revision on academy.content_revisions for select to tradecortex_public_mentorship_reader
    using (char_length(title) between 1 and 160 and char_length(body) between 1 and 20000
        and exists (
            select 1 from academy.content_entries entry
            where entry.id = content_revisions.entry_id and entry.published_revision_id = content_revisions.id
        ));

create index public_mentorship_slug_idx on academy.content_entries (slug collate "C")
    where kind = 'mentorship' and published_revision_id is not null;

create function public.list_tc_public_mentorships(p_after_slug text, p_limit integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if p_limit is null or p_limit not between 1 and 50 or (p_after_slug is not null
        and (char_length(p_after_slug) not between 1 and 100 or p_after_slug collate "C" !~ '^[a-z0-9]+(-[a-z0-9]+)*$')) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    return (
        with candidates as materialized (
            select entry.slug, revision.title, revision.body
            from academy.content_entries entry
            join academy.content_revisions revision on revision.entry_id = entry.id and revision.id = entry.published_revision_id
            where entry.kind = 'mentorship' and entry.published_revision_id is not null
                and (p_after_slug is null or entry.slug collate "C" > p_after_slug)
            order by entry.slug collate "C"
            limit p_limit + 1
        ), page as (
            select slug, title, body from candidates order by slug collate "C" limit p_limit
        )
        select jsonb_build_object(
            'outcome', 'ok',
            'items', coalesce(jsonb_agg(jsonb_build_object('slug', page.slug, 'title', page.title, 'body', page.body)
                order by page.slug collate "C"), '[]'::jsonb),
            'nextSlug', case when (select count(*) from candidates) > p_limit then max(page.slug collate "C") end
        ) from page
    );
end;
$$;

grant create on schema public to tradecortex_public_mentorship_reader;
alter function public.list_tc_public_mentorships(text, integer) owner to tradecortex_public_mentorship_reader;
revoke create on schema public from tradecortex_public_mentorship_reader;

revoke all on function public.list_tc_public_mentorships(text, integer) from public, anon, authenticated, service_role;
grant execute on function public.list_tc_public_mentorships(text, integer) to anon, authenticated;
