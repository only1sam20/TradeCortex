alter table academy.delivery_outbox
    add column delivery_uncertain boolean not null default false,
    add column prepared_lease_id uuid;

create role tradecortex_delivery_worker nologin noinherit nobypassrls;
grant tradecortex_delivery_worker to postgres;
grant usage on schema academy, public to tradecortex_delivery_worker;

grant select (id, enrolment_id, token_digest, recipient_email, expires_at, used_at, superseded_at)
    on academy.student_invitations to tradecortex_delivery_worker;
grant select (id, state) on academy.enrolments to tradecortex_delivery_worker;
grant select, update (state, ciphertext, key_ref, first_attempt_at, next_attempt_at, lease_id, lease_until,
    attempts, provider_message_id, final_at, last_error_code, delivery_uncertain, prepared_lease_id)
    on academy.delivery_outbox to tradecortex_delivery_worker;

create policy delivery_worker_invitation on academy.student_invitations for select
    to tradecortex_delivery_worker using (true);
create policy delivery_worker_enrolment on academy.enrolments for select
    to tradecortex_delivery_worker using (true);
create policy delivery_worker_read on academy.delivery_outbox for select
    to tradecortex_delivery_worker using (true);
create policy delivery_worker_update on academy.delivery_outbox for update
    to tradecortex_delivery_worker
    using (state in ('queued', 'leased', 'failed', 'uncertain')) with check (true);

-- Resend's provider key lasts 24 hours. Leave one minute for request and clock margin.
-- Only outbox rows are locked. A replacement can cancel the old lease without waiting
-- for a database transaction that contains a provider call.
create function public.claim_tc27_delivery(p_limit integer) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    at_time timestamptz := statement_timestamp();
    removed_count integer;
    jobs jsonb;
begin
    if p_limit is null or p_limit not between 1 and 10 then
        raise exception 'Invalid delivery batch size' using errcode = '22023';
    end if;

    with obsolete as (
        select outbox.id,
            case
                when invite.used_at is not null or invite.superseded_at is not null or enrolment.state <> 'invited' then 'cancelled'
                when outbox.delivery_uncertain or outbox.state = 'uncertain' or outbox.prepared_lease_id is not null then 'uncertain'
                else 'failed'
            end as state,
            case
                when invite.used_at is not null or invite.superseded_at is not null or enrolment.state <> 'invited' then 'INVITATION_UNAVAILABLE'
                when invite.expires_at <= at_time then 'INVITATION_EXPIRED'
                else 'RETRY_WINDOW_ENDED'
            end as code
        from academy.delivery_outbox as outbox
        join academy.student_invitations as invite on invite.id = outbox.invitation_id
        join academy.enrolments as enrolment on enrolment.id = invite.enrolment_id
        where outbox.state in ('queued', 'leased', 'failed', 'uncertain') and outbox.ciphertext is not null
          and (invite.used_at is not null or invite.superseded_at is not null or enrolment.state <> 'invited'
              or ((outbox.lease_until is null or outbox.lease_until <= at_time)
                  and (invite.expires_at <= at_time or outbox.first_attempt_at + interval '23 hours 59 minutes' <= at_time)))
        order by least(invite.expires_at, outbox.first_attempt_at + interval '23 hours 59 minutes'), outbox.id
        limit 100 for update of outbox skip locked
    )
    update academy.delivery_outbox as outbox
    set state = obsolete.state, ciphertext = null, key_ref = null, lease_id = null, lease_until = null,
        prepared_lease_id = null, delivery_uncertain = obsolete.state = 'uncertain', next_attempt_at = null,
        final_at = at_time, last_error_code = obsolete.code
    from obsolete where outbox.id = obsolete.id;
    get diagnostics removed_count = row_count;

    with due as (
        select outbox.id, invite.recipient_email, invite.token_digest,
            least(at_time + interval '2 minutes', invite.expires_at, outbox.first_attempt_at + interval '23 hours 59 minutes') as lease_deadline
        from academy.delivery_outbox as outbox
        join academy.student_invitations as invite on invite.id = outbox.invitation_id
        join academy.enrolments as enrolment on enrolment.id = invite.enrolment_id
        where ((outbox.state = 'queued' and coalesce(outbox.next_attempt_at, outbox.created_at) <= at_time)
                or (outbox.state = 'leased' and outbox.lease_until <= at_time))
          and outbox.ciphertext is not null and invite.used_at is null and invite.superseded_at is null
          and enrolment.state = 'invited' and invite.expires_at > at_time + interval '15 seconds'
          and (outbox.first_attempt_at is null or outbox.first_attempt_at + interval '23 hours 59 minutes' > at_time + interval '15 seconds')
        order by coalesce(outbox.next_attempt_at, outbox.created_at), outbox.id
        limit p_limit for update of outbox skip locked
    ), leased as (
        update academy.delivery_outbox as outbox
        set state = 'leased', lease_id = gen_random_uuid(), lease_until = due.lease_deadline,
            next_attempt_at = null, final_at = null,
            delivery_uncertain = outbox.delivery_uncertain or (outbox.state = 'leased' and outbox.prepared_lease_id is not null),
            prepared_lease_id = null
        from due where outbox.id = due.id
        returning outbox.id, outbox.lease_id, outbox.created_at, outbox.ciphertext, outbox.key_ref, due.recipient_email, due.token_digest
    )
    select coalesce(jsonb_agg(jsonb_build_object('outboxId', id, 'leaseId', lease_id,
        'ciphertext', encode(ciphertext, 'hex'), 'keyRef', key_ref, 'recipientEmail', recipient_email,
        'tokenDigest', encode(token_digest, 'hex')) order by created_at, id), '[]'::jsonb)
    into jobs from leased;

    return jsonb_build_object('cleared', removed_count, 'jobs', jobs);
end;
$$;

create function public.prepare_tc27_delivery(p_id uuid, p_lease uuid) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare
    at_time timestamptz := statement_timestamp();
begin
    update academy.delivery_outbox as outbox
    set attempts = outbox.attempts + 1, first_attempt_at = coalesce(outbox.first_attempt_at, at_time),
        prepared_lease_id = p_lease
    from academy.student_invitations as invite
    join academy.enrolments as enrolment on enrolment.id = invite.enrolment_id
    where outbox.id = p_id and outbox.state = 'leased' and outbox.lease_id = p_lease
      and outbox.prepared_lease_id is null and outbox.lease_until > at_time + interval '15 seconds'
      and outbox.invitation_id = invite.id and outbox.ciphertext is not null
      and invite.used_at is null and invite.superseded_at is null and enrolment.state = 'invited'
      and invite.expires_at > at_time + interval '15 seconds'
      and (outbox.first_attempt_at is null or outbox.first_attempt_at + interval '23 hours 59 minutes' > at_time + interval '15 seconds');
    return found;
end;
$$;

create function public.settle_tc27_delivery(p_id uuid, p_lease uuid, p_outcome text, p_provider_id text, p_code text)
returns text language plpgsql volatile security definer set search_path = '' as $$
declare
    settled_state text;
begin
    if p_outcome is null or p_outcome not in ('accepted', 'failed', 'uncertain')
        or (p_outcome = 'accepted' and (p_provider_id is null or p_provider_id !~ '^[A-Za-z0-9_.@-]{1,160}$' or p_code is not null))
        or (p_outcome <> 'accepted' and (p_provider_id is not null or p_code is null or p_code !~ '^[A-Z0-9_]{1,64}$')) then
        raise exception 'Invalid delivery outcome' using errcode = '22023';
    end if;

    update academy.delivery_outbox as outbox
    set state = case when p_outcome <> 'accepted' and outbox.delivery_uncertain then 'uncertain' else p_outcome end,
        ciphertext = case when p_outcome = 'accepted' then null else outbox.ciphertext end,
        key_ref = case when p_outcome = 'accepted' then null else outbox.key_ref end,
        delivery_uncertain = p_outcome <> 'accepted' and (p_outcome = 'uncertain' or outbox.delivery_uncertain),
        provider_message_id = p_provider_id, last_error_code = p_code,
        next_attempt_at = null, final_at = statement_timestamp(),
        prepared_lease_id = null, lease_id = null, lease_until = null
    where outbox.id = p_id and outbox.state = 'leased' and outbox.lease_id = p_lease
      and outbox.lease_until > statement_timestamp()
      and (p_outcome = 'failed' or outbox.prepared_lease_id = p_lease)
    returning outbox.state into settled_state;

    return settled_state;
end;
$$;

grant create on schema public to tradecortex_delivery_worker;
alter function public.claim_tc27_delivery(integer) owner to tradecortex_delivery_worker;
alter function public.prepare_tc27_delivery(uuid, uuid) owner to tradecortex_delivery_worker;
alter function public.settle_tc27_delivery(uuid, uuid, text, text, text) owner to tradecortex_delivery_worker;
revoke create on schema public from tradecortex_delivery_worker;

revoke all on function public.claim_tc27_delivery(integer), public.prepare_tc27_delivery(uuid, uuid),
    public.settle_tc27_delivery(uuid, uuid, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.claim_tc27_delivery(integer), public.prepare_tc27_delivery(uuid, uuid),
    public.settle_tc27_delivery(uuid, uuid, text, text, text) to service_role;
