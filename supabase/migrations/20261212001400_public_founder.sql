create role tradecortex_public_founder_reader nologin noinherit nobypassrls;
grant tradecortex_public_founder_reader to postgres;
grant usage on schema academy, public to tradecortex_public_founder_reader;

grant select (id, kind, slug, published_revision_id)
    on academy.content_entries to tradecortex_public_founder_reader;
grant select (id, entry_id, title, body, attributes)
    on academy.content_revisions to tradecortex_public_founder_reader;

create policy public_founder_entry on academy.content_entries for select to tradecortex_public_founder_reader
    using (kind = 'founder' and slug = 'founder' and published_revision_id is not null);

create policy public_founder_revision on academy.content_revisions for select to tradecortex_public_founder_reader
    using (char_length(title) between 1 and 120 and char_length(body) between 1 and 20000
        and exists (
            select 1 from academy.content_entries entry
            where entry.id = content_revisions.entry_id and entry.published_revision_id = content_revisions.id
        ));

create function public.read_tc_public_founder() returns jsonb
language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'profile', jsonb_build_object(
            'name', revision.title,
            'body', revision.body,
            'photoAssetRef', case when (revision.attributes->>'photoAssetRef') collate "C"
                ~ '^founder-[a-z0-9][a-z0-9_-]{0,55}[.](webp|png|jpe?g)$'
                then revision.attributes->>'photoAssetRef' end
        ))
        from academy.content_entries entry
        join academy.content_revisions revision on revision.entry_id = entry.id and revision.id = entry.published_revision_id
        where entry.kind = 'founder' and entry.slug = 'founder'
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

grant create on schema public to tradecortex_public_founder_reader;
alter function public.read_tc_public_founder() owner to tradecortex_public_founder_reader;
revoke create on schema public from tradecortex_public_founder_reader;

revoke all on function public.read_tc_public_founder() from public, anon, authenticated, service_role;
grant execute on function public.read_tc_public_founder() to anon, authenticated;
