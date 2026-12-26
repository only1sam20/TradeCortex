alter table academy.evidence_objects
    add column purge_reason text check (purge_reason in ('queued', 'abandoned', 'declined')),
    add column purge_lease_id uuid,
    add column purge_lease_until timestamptz,
    add check ((purge_lease_id is null) = (purge_lease_until is null));

create role tradecortex_evidence_cleanup nologin noinherit;
grant usage on schema academy to tradecortex_evidence_cleanup;
grant select (id), update (id) on academy.reviews to tradecortex_evidence_cleanup;
grant select (id, review_id, submitted_at, consented_at) on academy.review_revisions to tradecortex_evidence_cleanup;
grant select (id, expires_at, used_at, superseded_at) on academy.review_invitations to tradecortex_evidence_cleanup;
grant select (id, revision_id, invitation_id, state, original_key, display_key, media_type, approved_at,
    reservation_expires_at, upload_grant_expires_at, verification_until, purge_after, purge_reason,
    purge_lease_id, purge_lease_until), update (state, original_key, display_key, verification_id, verification_until,
    purge_after, purge_reason, purge_lease_id, purge_lease_until) on academy.evidence_objects to tradecortex_evidence_cleanup;
grant insert (actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_evidence_cleanup;

create policy evidence_cleanup_read_reviews on academy.reviews for select to tradecortex_evidence_cleanup using (true);
-- The review lock serializes cleanup with invitation, submission and moderation operations.
create policy evidence_cleanup_lock_reviews on academy.reviews for update to tradecortex_evidence_cleanup
    using (true) with check (false);
create policy evidence_cleanup_read_revisions on academy.review_revisions for select to tradecortex_evidence_cleanup using (true);
create policy evidence_cleanup_read_invitations on academy.review_invitations for select to tradecortex_evidence_cleanup using (true);
create policy evidence_cleanup_read on academy.evidence_objects for select to tradecortex_evidence_cleanup
    using (approved_at is null);
create policy evidence_cleanup_update on academy.evidence_objects for update to tradecortex_evidence_cleanup
    using (approved_at is null and state <> 'purged') with check (approved_at is null and state in ('purge_due', 'purged'));
create policy evidence_cleanup_audit on academy.admin_activity for insert to tradecortex_evidence_cleanup
    with check (actor_kind = 'system' and actor_profile_id is null and action = 'review.evidence_purged'
        and target_kind = 'review' and related_id is not null and previous_state = 'purge_due' and new_state = 'purged');

create function academy.tc_review_evidence_cleanup_due(
    p_now timestamptz, p_queued_seconds integer, p_pending_seconds integer, p_id uuid
) returns table (evidence_id uuid, review_id uuid, reason text, base_at timestamptz, due_at timestamptz)
language sql stable set search_path = '' as $$
    select e.id, revision.review_id, candidate.reason, candidate.base_at, deadline.due_at
    from academy.evidence_objects e
    join academy.review_revisions revision on revision.id = e.revision_id
    left join academy.review_invitations invite on invite.id = e.invitation_id
    cross join lateral (
        select case
            when e.state in ('purge_due', 'rejected') then coalesce(e.purge_reason, 'queued')
            when e.state = 'reserved' then 'abandoned'
            when e.state = 'ready' and revision.submitted_at is null and invite.used_at is null
                and invite.id is not null then 'abandoned'
            when e.state = 'ready' and revision.submitted_at is not null and revision.consented_at is null then 'declined'
        end as reason,
        case
            when e.state in ('purge_due', 'rejected') then e.purge_after
            when e.state = 'reserved' then least(e.reservation_expires_at, invite.expires_at, invite.superseded_at)
            when revision.submitted_at is null then least(invite.expires_at, invite.superseded_at)
            else revision.submitted_at
        end as base_at
    ) candidate
    cross join lateral (
        select greatest(candidate.base_at + make_interval(secs => case when candidate.reason = 'queued'
            then p_queued_seconds else p_pending_seconds end), e.upload_grant_expires_at, e.verification_until) as due_at
    ) deadline
    where (p_id is null or e.id = p_id) and e.approved_at is null and e.state <> 'purged'
        and candidate.reason is not null and isfinite(candidate.base_at)
        and deadline.due_at <= p_now and (e.purge_lease_until is null or e.purge_lease_until <= p_now);
$$;
revoke all on function academy.tc_review_evidence_cleanup_due(timestamptz, integer, integer, uuid)
    from public, anon, authenticated, service_role;
grant execute on function academy.tc_review_evidence_cleanup_due(timestamptz, integer, integer, uuid)
    to tradecortex_evidence_cleanup;

create function public.claim_tc_review_evidence_cleanup(p_queued_seconds integer, p_pending_seconds integer, p_limit integer)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    v_now timestamptz := clock_timestamp();
    candidate_id uuid;
    candidate record;
    job jsonb;
    jobs jsonb := '[]'::jsonb;
begin
    if p_queued_seconds is null or p_queued_seconds < 0 or p_pending_seconds is null or p_pending_seconds < 0
        or p_limit is null or p_limit not between 1 and 4 then return null; end if;

    for candidate_id in
        select due.evidence_id from academy.tc_review_evidence_cleanup_due(v_now, p_queued_seconds, p_pending_seconds, null) due
        join academy.reviews review on review.id = due.review_id
        order by due.due_at, due.evidence_id limit p_limit for update of review skip locked
    loop
        -- Recheck in a new statement after obtaining the same parent lock used by writers.
        select * into candidate from academy.tc_review_evidence_cleanup_due(v_now, p_queued_seconds, p_pending_seconds, candidate_id);
        if not found then continue; end if;

        update academy.evidence_objects e set state = 'purge_due', purge_reason = candidate.reason, purge_after = candidate.base_at,
            purge_lease_id = gen_random_uuid(), purge_lease_until = clock_timestamp() + interval '5 minutes',
            verification_id = null, verification_until = null
        where e.id = candidate_id and e.approved_at is null and e.state <> 'purged'
        returning jsonb_build_object('id', e.id, 'leaseId', e.purge_lease_id, 'revisionId', e.revision_id,
            'originalKey', e.original_key, 'displayKey', e.display_key, 'mediaType', e.media_type) into job;
        if found then jobs := jobs || jsonb_build_array(job); end if;
    end loop;
    return jobs;
end;
$$;

create function public.finish_tc_review_evidence_cleanup(p_id uuid, p_lease uuid)
returns boolean language plpgsql volatile security definer set search_path = '' as $$
declare
    target_review uuid;
begin
    select revision.review_id into target_review from academy.evidence_objects e
    join academy.review_revisions revision on revision.id = e.revision_id where e.id = p_id;
    if not found then return false; end if;

    update academy.evidence_objects e set state = 'purged', original_key = null, display_key = null,
        purge_lease_id = null, purge_lease_until = null
    where e.id = p_id and e.state = 'purge_due' and e.purge_lease_id = p_lease and e.purge_lease_until > clock_timestamp();
    if not found then return false; end if;

    insert into academy.admin_activity (actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    values ('system', 'review.evidence_purged', 'review', target_review, p_id, 'purge_due', 'purged');
    return true;
end;
$$;

grant create on schema public to tradecortex_evidence_cleanup;
alter function public.claim_tc_review_evidence_cleanup(integer, integer, integer) owner to tradecortex_evidence_cleanup;
alter function public.finish_tc_review_evidence_cleanup(uuid, uuid) owner to tradecortex_evidence_cleanup;
revoke create on schema public from tradecortex_evidence_cleanup;
revoke all on function public.claim_tc_review_evidence_cleanup(integer, integer, integer),
    public.finish_tc_review_evidence_cleanup(uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public.claim_tc_review_evidence_cleanup(integer, integer, integer),
    public.finish_tc_review_evidence_cleanup(uuid, uuid) to service_role;
