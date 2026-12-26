alter table academy.review_revisions add column auto_approval_policy_version text
    check (auto_approval_policy_version collate "C" ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$');

create role tradecortex_review_auto_approver nologin noinherit nobypassrls;
grant usage on schema academy to tradecortex_review_auto_approver;
grant select (id, state, latest_revision_id, verified_at, mentorship_entry_id, published_revision_id, published_at),
    update (state, published_revision_id, published_at) on academy.reviews to tradecortex_review_auto_approver;
grant select (id, review_id, submitted_at, submission_notice_version, consent_version, consented_at, consent_revoked_at,
    public_name, body, auto_approval_policy_version), update (auto_approval_policy_version)
    on academy.review_revisions to tradecortex_review_auto_approver;
grant select (review_id, token_digest, used_at, expires_at, superseded_at) on academy.review_invitations
    to tradecortex_review_auto_approver;
grant select (revision_id, state, approved_at) on academy.evidence_objects to tradecortex_review_auto_approver;
grant select (id, kind, published_revision_id) on academy.content_entries to tradecortex_review_auto_approver;
grant insert (actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    on academy.admin_activity to tradecortex_review_auto_approver;

create policy review_auto_read on academy.reviews for select to tradecortex_review_auto_approver
    using (state in ('pending', 'published'));
create policy review_auto_publish on academy.reviews for update to tradecortex_review_auto_approver
    using (state = 'pending') with check (state = 'published' and published_revision_id = latest_revision_id);
create policy review_auto_read_revision on academy.review_revisions for select to tradecortex_review_auto_approver
    using (submitted_at is not null);
create policy review_auto_record_policy on academy.review_revisions for update to tradecortex_review_auto_approver
    using (submitted_at is not null and auto_approval_policy_version is null)
    with check (submitted_at is not null and auto_approval_policy_version is not null);
create policy review_auto_used_invitation on academy.review_invitations for select to tradecortex_review_auto_approver
    using (used_at is not null and superseded_at is null);
create policy review_auto_evidence on academy.evidence_objects for select to tradecortex_review_auto_approver
    using (state = 'ready' or approved_at is not null);
create policy review_auto_mentorship on academy.content_entries for select to tradecortex_review_auto_approver
    using (kind = 'mentorship' and published_revision_id is not null);
create policy review_auto_audit on academy.admin_activity for insert to tradecortex_review_auto_approver
    with check (actor_kind = 'system' and actor_profile_id is null and action = 'review.auto_published'
        and target_kind = 'review' and related_id is not null and previous_state = 'pending' and new_state = 'published');

create function public.auto_publish_tc_text_review(p_token_digest text, p_submitted_at timestamptz,
    p_notice_version text, p_policy_version text) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare
    selected_review_id uuid;
    selected_review record;
    decided_at timestamptz;
begin
    if p_token_digest is null or p_token_digest collate "C" !~ '^[a-f0-9]{64}$'
        or p_submitted_at is null or not isfinite(p_submitted_at)
        or p_notice_version is null or char_length(p_notice_version) not between 1 and 80 or p_notice_version !~ '[^[:space:]]'
        or p_policy_version is null or p_policy_version collate "C" !~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$' then
        return false;
    end if;

    select invite.review_id into selected_review_id from academy.review_invitations invite
    where invite.token_digest = decode(p_token_digest, 'hex') and invite.used_at = p_submitted_at
        and invite.used_at <= invite.expires_at and invite.superseded_at is null;
    if not found then return false; end if;

    -- Serialize with founder moderation, eligibility and contributor submission.
    select review.state, review.latest_revision_id, review.verified_at, review.mentorship_entry_id
    into selected_review from academy.reviews review where review.id = selected_review_id for update;
    if not found or selected_review.state <> 'pending' or not isfinite(selected_review.verified_at)
        or selected_review.verified_at > p_submitted_at then return false; end if;

    decided_at := clock_timestamp();
    if p_submitted_at > decided_at or not exists (
        select 1 from academy.review_revisions revision
        where revision.id = selected_review.latest_revision_id and revision.review_id = selected_review_id
            and revision.submitted_at = p_submitted_at and revision.consented_at = p_submitted_at
            and revision.submission_notice_version = p_notice_version and revision.consent_version = p_notice_version
            and revision.consent_revoked_at is null and revision.auto_approval_policy_version is null
            and char_length(revision.public_name) between 1 and 100 and revision.public_name ~ '[^[:space:]]'
            and char_length(revision.body) between 1 and 6000 and revision.body ~ '[^[:space:]]'
    ) or exists (
        select 1 from academy.evidence_objects e where e.revision_id = selected_review.latest_revision_id
            and (e.state = 'ready' or e.approved_at is not null)
    ) or (selected_review.mentorship_entry_id is not null and not exists (
        select 1 from academy.content_entries entry where entry.id = selected_review.mentorship_entry_id
            and entry.kind = 'mentorship' and entry.published_revision_id is not null
    )) then return false; end if;

    update academy.review_revisions set auto_approval_policy_version = p_policy_version
    where id = selected_review.latest_revision_id;
    update academy.reviews set state = 'published', published_revision_id = selected_review.latest_revision_id,
        published_at = decided_at where id = selected_review_id;
    insert into academy.admin_activity (actor_kind, action, target_kind, target_id, related_id, previous_state, new_state)
    values ('system', 'review.auto_published', 'review', selected_review_id, selected_review.latest_revision_id, 'pending', 'published');
    return true;
end;
$$;

grant create on schema public to tradecortex_review_auto_approver;
alter function public.auto_publish_tc_text_review(text, timestamptz, text, text) owner to tradecortex_review_auto_approver;
revoke create on schema public from tradecortex_review_auto_approver;
revoke all on function public.auto_publish_tc_text_review(text, timestamptz, text, text)
    from public, anon, authenticated, service_role;
grant execute on function public.auto_publish_tc_text_review(text, timestamptz, text, text) to service_role;
