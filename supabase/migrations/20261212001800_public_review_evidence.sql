grant select (id, revision_id, display_key, media_type)
    on academy.evidence_objects to tradecortex_public_review_reader;

create policy public_review_evidence on academy.evidence_objects for select to tradecortex_public_review_reader
    using (state = 'ready' and isfinite(approved_at)
        and case media_type
            when 'image/webp' then display_key = 'display/' || revision_id || '/' || id || '.webp'
            when 'image/png' then display_key = 'display/' || revision_id || '/' || id || '.png'
            when 'image/jpeg' then display_key in ('display/' || revision_id || '/' || id || '.jpg',
                'display/' || revision_id || '/' || id || '.jpeg')
            else false end
        and exists (
            select 1 from academy.review_revisions revision
            join academy.reviews review on review.id = revision.review_id and review.published_revision_id = revision.id
            where revision.id = evidence_objects.revision_id
                and evidence_objects.approved_at between revision.consented_at and review.published_at
        ));

create or replace function academy.public_review_evidence(p_review_id uuid, p_revision_id uuid) returns jsonb
language sql stable set search_path = '' as $$
    select coalesce(jsonb_agg(jsonb_build_object('id', evidence.id,
        'path', '/api/v1/public/reviews/' || revision.review_id || '/evidence/' || evidence.id)
        order by evidence.id), '[]'::jsonb)
    from academy.evidence_objects evidence
    join academy.review_revisions revision on revision.id = evidence.revision_id
    where revision.review_id = p_review_id and revision.id = p_revision_id;
$$;

create function public.read_tc_review_evidence(p_review_id uuid, p_evidence_id uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
    select coalesce((
        select jsonb_build_object('outcome', 'ok', 'displayKey', evidence.display_key,
            'mediaType', evidence.media_type, 'revisionId', evidence.revision_id)
        from academy.evidence_objects evidence
        join academy.review_revisions revision on revision.id = evidence.revision_id
        where revision.review_id = p_review_id and evidence.id = p_evidence_id
    ), jsonb_build_object('outcome', 'unavailable'));
$$;

grant create on schema public to tradecortex_public_review_reader;
alter function public.read_tc_review_evidence(uuid, uuid) owner to tradecortex_public_review_reader;
revoke create on schema public from tradecortex_public_review_reader;

revoke all on function public.read_tc_review_evidence(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public.read_tc_review_evidence(uuid, uuid) to service_role;
