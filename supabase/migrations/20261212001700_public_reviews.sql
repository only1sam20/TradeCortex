create role tradecortex_public_review_reader nologin noinherit nobypassrls;
grant tradecortex_public_review_reader to postgres;
grant usage on schema academy, public to tradecortex_public_review_reader;
grant execute on function academy.admission_timestamp(timestamptz) to tradecortex_public_review_reader;

grant select (id, kind, slug, published_revision_id)
    on academy.content_entries to tradecortex_public_review_reader;
grant select (id, mentorship_entry_id, state, published_revision_id, published_at)
    on academy.reviews to tradecortex_public_review_reader;
grant select (id, review_id, public_name, body, consented_at)
    on academy.review_revisions to tradecortex_public_review_reader;

create policy public_review_mentorship on academy.content_entries for select to tradecortex_public_review_reader
    using (kind = 'mentorship' and published_revision_id is not null
        and char_length(slug) between 1 and 100 and slug collate "C" ~ '^[a-z0-9]+(-[a-z0-9]+)*$');

create policy public_review_entry on academy.reviews for select to tradecortex_public_review_reader
    using (state = 'published' and published_revision_id is not null and isfinite(published_at)
        and (mentorship_entry_id is null or exists (
            select 1 from academy.content_entries entry where entry.id = reviews.mentorship_entry_id
        )));

create policy public_review_revision on academy.review_revisions for select to tradecortex_public_review_reader
    using (submitted_at is not null and consent_version is not null and consented_at is not null
        and consent_revoked_at is null and char_length(public_name) between 1 and 100
        and char_length(body) between 1 and 6000 and exists (
            select 1 from academy.reviews review where review.id = review_revisions.review_id
                and review.published_revision_id = review_revisions.id and review_revisions.consented_at <= review.published_at
        ));

create index public_review_publication_idx on academy.reviews (published_at desc, id desc) where state = 'published';

create function academy.public_review_evidence(p_review_id uuid, p_revision_id uuid) returns jsonb
language sql stable set search_path = '' as $$
    select '[]'::jsonb;
$$;

revoke execute on function academy.public_review_evidence(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function academy.public_review_evidence(uuid, uuid) to tradecortex_public_review_reader;

create function public.list_tc_public_reviews(
    p_mentorship_slug text, p_after_published_at timestamptz, p_after_id uuid, p_limit integer
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if p_limit is null or p_limit not between 1 and 50
        or (p_after_published_at is null) <> (p_after_id is null)
        or (p_after_published_at is not null and not isfinite(p_after_published_at))
        or (p_mentorship_slug is not null and (char_length(p_mentorship_slug) not between 1 and 100
            or p_mentorship_slug collate "C" !~ '^[a-z0-9]+(-[a-z0-9]+)*$')) then
        return jsonb_build_object('outcome', 'invalid');
    end if;

    return (
        with candidates as materialized (
            select review.id, review.published_at, revision.id as revision_id, revision.public_name, revision.body, mentorship.slug
            from academy.reviews review
            join academy.review_revisions revision on revision.review_id = review.id and revision.id = review.published_revision_id
            left join academy.content_entries mentorship on mentorship.id = review.mentorship_entry_id
            where review.state = 'published'
                and (p_mentorship_slug is null or mentorship.slug collate "C" = p_mentorship_slug)
                and (p_after_published_at is null or (review.published_at, review.id) < (p_after_published_at, p_after_id))
            order by review.published_at desc, review.id desc
            limit p_limit + 1
        ), page as (
            select * from candidates order by published_at desc, id desc limit p_limit
        )
        select jsonb_build_object(
            'outcome', 'ok',
            'items', coalesce(jsonb_agg(jsonb_build_object('id', page.id, 'displayName', page.public_name,
                'feedback', page.body, 'mentorshipSlug', page.slug,
                'evidence', academy.public_review_evidence(page.id, page.revision_id),
                'publishedAt', academy.admission_timestamp(page.published_at)) order by page.published_at desc, page.id desc), '[]'::jsonb),
            'nextPosition', case when (select count(*) from candidates) > p_limit then (
                select jsonb_build_array(academy.admission_timestamp(published_at), id) from page
                order by published_at, id limit 1
            ) end
        ) from page
    );
end;
$$;

grant create on schema public to tradecortex_public_review_reader;
alter function public.list_tc_public_reviews(text, timestamptz, uuid, integer) owner to tradecortex_public_review_reader;
revoke create on schema public from tradecortex_public_review_reader;

revoke all on function public.list_tc_public_reviews(text, timestamptz, uuid, integer) from public, anon, authenticated, service_role;
grant execute on function public.list_tc_public_reviews(text, timestamptz, uuid, integer) to anon, authenticated;
