create role tradecortex_public_home_reader nologin noinherit nobypassrls;
grant tradecortex_public_home_reader to postgres;
grant usage on schema academy, public to tradecortex_public_home_reader;

grant select (id, kind, slug, published_revision_id)
    on academy.content_entries to tradecortex_public_home_reader;
grant select (id, entry_id, title, body, attributes)
    on academy.content_revisions to tradecortex_public_home_reader;

create policy public_home_entry on academy.content_entries for select to tradecortex_public_home_reader
    using (kind = 'home' and slug = 'home' and published_revision_id is not null);
create policy public_home_revision on academy.content_revisions for select to tradecortex_public_home_reader
    using (char_length(title) between 1 and 160 and char_length(body) between 1 and 20000
        and exists (
            select 1 from academy.content_entries entry
            where entry.id = content_revisions.entry_id and entry.published_revision_id = content_revisions.id
        ));

create function public.read_tc_public_home() returns jsonb
language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'home', jsonb_build_object(
            'title', revision.title,
            'body', revision.body,
            'youtubeVideoId', case
                when revision.attributes->>'youtubeVideoId' collate "C" ~ '^[A-Za-z0-9_-]{11}$'
                then revision.attributes->>'youtubeVideoId' end
        ))
        from academy.content_entries entry
        join academy.content_revisions revision on revision.entry_id = entry.id and revision.id = entry.published_revision_id
        where entry.kind = 'home' and entry.slug = 'home'
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

grant create on schema public to tradecortex_public_home_reader;
alter function public.read_tc_public_home() owner to tradecortex_public_home_reader;
revoke create on schema public from tradecortex_public_home_reader;

revoke all on function public.read_tc_public_home() from public, anon, authenticated, service_role;
grant execute on function public.read_tc_public_home() to anon, authenticated;
