alter table academy.enquiries add column version integer not null default 1 check (version > 0);

create index enquiries_recent on academy.enquiries (received_at desc, id desc);
create index enquiries_state_recent on academy.enquiries (state, received_at desc, id desc);

create function academy.bump_enquiry_version() returns trigger
language plpgsql set search_path = '' as $$
begin
    new.version := old.version + 1;
    return new;
end;
$$;
revoke all on function academy.bump_enquiry_version() from public, anon, authenticated, service_role;
create trigger bump_enquiry_version before update on academy.enquiries
    for each row execute function academy.bump_enquiry_version();

create role tradecortex_enquiry_intake nologin noinherit nobypassrls;
create role tradecortex_enquiry_admin nologin noinherit nobypassrls;
grant tradecortex_enquiry_intake, tradecortex_enquiry_admin to postgres;
grant usage on schema academy, public to tradecortex_enquiry_intake, tradecortex_enquiry_admin;

grant insert (name, email, message), select (received_at) on academy.enquiries to tradecortex_enquiry_intake;
grant select, insert, update (request_count), delete on academy.abuse_counters to tradecortex_enquiry_intake;
create policy enquiry_intake_insert on academy.enquiries for insert to tradecortex_enquiry_intake with check (state = 'new');
create policy enquiry_intake_receipt on academy.enquiries for select to tradecortex_enquiry_intake using (true);
create policy enquiry_abuse_counters on academy.abuse_counters for all to tradecortex_enquiry_intake
    using (purpose in ('enquiry_network', 'enquiry_email')) with check (purpose in ('enquiry_network', 'enquiry_email'));

grant select (id, auth_user_id, email) on academy.profiles to tradecortex_enquiry_admin;
grant select (profile_id, role) on academy.role_assignments to tradecortex_enquiry_admin;
grant execute on function academy.current_auth_subject(), academy.verified_auth_email(uuid) to tradecortex_enquiry_admin;
grant select, update (state, handled_at, handled_by) on academy.enquiries to tradecortex_enquiry_admin;
grant insert on academy.admin_activity to tradecortex_enquiry_admin;
create policy enquiry_admin_profile on academy.profiles for select to tradecortex_enquiry_admin
    using (auth_user_id = (select academy.current_auth_subject()));
create policy enquiry_admin_role on academy.role_assignments for select to tradecortex_enquiry_admin
    using (profile_id in (select id from academy.profiles));

create function academy.current_enquiry_founder() returns uuid
language sql stable set search_path = '' as $$
    select profile.id
    from academy.profiles as profile
    join academy.role_assignments as assignment on assignment.profile_id = profile.id
    where profile.auth_user_id = (select academy.current_auth_subject())
      and profile.email = academy.verified_auth_email(profile.auth_user_id)
      and assignment.role = 'founder_admin'
      and nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'aal' = 'aal2';
$$;
revoke all on function academy.current_enquiry_founder() from public, anon, authenticated, service_role;
grant execute on function academy.current_enquiry_founder() to tradecortex_enquiry_admin;

create policy enquiry_admin_select on academy.enquiries for select to tradecortex_enquiry_admin
    using ((select academy.current_enquiry_founder()) is not null);
create policy enquiry_admin_update on academy.enquiries for update to tradecortex_enquiry_admin
    using ((select academy.current_enquiry_founder()) is not null)
    with check (handled_by = (select academy.current_enquiry_founder()));
create policy enquiry_admin_audit on academy.admin_activity for insert to tradecortex_enquiry_admin
    with check (actor_profile_id = (select academy.current_enquiry_founder()) and actor_kind = 'founder'
        and target_kind = 'enquiry' and action = 'enquiry.state_changed');

create function academy.count_enquiry_request(bucket text, digest bytea, bucket_start timestamptz, cap integer)
returns boolean language sql volatile set search_path = '' as $$
    insert into academy.abuse_counters as counters (purpose, subject_digest, window_started_at, expires_at, request_count)
    values (bucket, digest, bucket_start, bucket_start + interval '15 minutes', 1)
    on conflict (purpose, subject_digest, window_started_at) do update
    set request_count = counters.request_count + 1 where counters.request_count < cap
    returning true;
$$;
revoke all on function academy.count_enquiry_request(text, bytea, timestamptz, integer) from public, anon, authenticated, service_role;
grant execute on function academy.count_enquiry_request(text, bytea, timestamptz, integer) to tradecortex_enquiry_intake;

create function public.submit_tc27_enquiry(p_name text, p_email text, p_message text, p_network text, p_sender text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
    received timestamptz;
    bucket_start timestamptz := date_bin(interval '15 minutes', statement_timestamp(), timestamptz '2000-01-01 00:00:00+00');
begin
    if coalesce(char_length(btrim(p_name)), 0) not between 1 and 120
        or coalesce(char_length(p_email), 0) not between 1 and 254
        or p_email <> lower(btrim(p_email))
        or p_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
        or coalesce(char_length(btrim(p_message)), 0) not between 1 and 2000
        or p_network is null or p_network !~ '^[a-f0-9]{64}$'
        or p_sender is null or p_sender !~ '^[a-f0-9]{64}$' then
        raise exception 'Invalid enquiry input' using errcode = '22023';
    end if;

    delete from academy.abuse_counters where (purpose, subject_digest, window_started_at) in (
        select purpose, subject_digest, window_started_at from academy.abuse_counters
        where expires_at <= statement_timestamp() order by expires_at limit 100 for update skip locked
    );
    if not coalesce(academy.count_enquiry_request('enquiry_network', decode(p_network, 'hex'), bucket_start, 20), false)
        or not coalesce(academy.count_enquiry_request('enquiry_email', decode(p_sender, 'hex'), bucket_start, 5), false) then
        return jsonb_build_object('retryAfter', greatest(1, ceil(extract(epoch from bucket_start + interval '15 minutes' - statement_timestamp()))));
    end if;

    insert into academy.enquiries (name, email, message) values (btrim(p_name), p_email, btrim(p_message))
    returning received_at into received;
    return jsonb_build_object('receivedAt', to_char(received at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'));
end;
$$;

create function academy.enquiry_document(row_data academy.enquiries) returns jsonb
language sql stable set search_path = '' as $$
    select jsonb_build_object('id', row_data.id, 'name', row_data.name, 'email', row_data.email,
        'message', row_data.message,
        'receivedAt', to_char(row_data.received_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'), 'state', row_data.state,
        'enrolmentId', row_data.enrolment_id, 'version', row_data.version);
$$;
revoke all on function academy.enquiry_document(academy.enquiries) from public, anon, authenticated, service_role;
grant execute on function academy.enquiry_document(academy.enquiries) to tradecortex_enquiry_admin;

create function public.list_tc27_enquiries(p_state text, p_limit integer, p_before timestamptz, p_before_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_enquiry_founder() is null then raise insufficient_privilege; end if;
    if p_limit is null or p_limit not between 1 and 51
        or (p_state is not null and p_state not in ('new', 'reviewed', 'linked', 'closed'))
        or (p_before is null) <> (p_before_id is null) then
        raise exception 'Invalid enquiry list parameters' using errcode = '22023';
    end if;

    return (
        select coalesce(jsonb_agg(academy.enquiry_document(enquiry.row_data) order by enquiry.received_at desc, enquiry.id desc), '[]'::jsonb)
        from (
            select entry as row_data, entry.received_at, entry.id from academy.enquiries as entry
            where (p_state is null or entry.state = p_state)
              and (p_before is null or (entry.received_at, entry.id) < (p_before, p_before_id))
            order by entry.received_at desc, entry.id desc limit p_limit
        ) as enquiry
    );
end;
$$;

create function public.read_tc27_enquiry(p_id uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
    if academy.current_enquiry_founder() is null then raise insufficient_privilege; end if;
    return (select academy.enquiry_document(entry) from academy.enquiries as entry where entry.id = p_id);
end;
$$;

create function public.update_tc27_enquiry(p_id uuid, p_version integer, p_state text) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
    founder uuid := academy.current_enquiry_founder();
    entry academy.enquiries;
    previous text;
begin
    if founder is null then raise insufficient_privilege; end if;
    if p_state is null or p_state not in ('reviewed', 'closed') or p_version is null or p_version < 0 then
        raise exception 'Invalid enquiry update' using errcode = '22023';
    end if;

    select * into entry from academy.enquiries where id = p_id for update;
    if not found then return jsonb_build_object('outcome', 'missing'); end if;
    if entry.version <> p_version then return jsonb_build_object('outcome', 'stale'); end if;
    previous := entry.state;
    if previous = p_state then return jsonb_build_object('outcome', 'saved', 'entry', academy.enquiry_document(entry)); end if;
    if previous = 'closed' or (p_state = 'reviewed' and previous <> 'new') then
        return jsonb_build_object('outcome', 'conflict');
    end if;

    update academy.enquiries set state = p_state, handled_by = founder, handled_at = statement_timestamp()
    where id = p_id returning * into entry;
    insert into academy.admin_activity (actor_profile_id, actor_kind, action, target_kind, target_id, previous_state, new_state)
    values (founder, 'founder', 'enquiry.state_changed', 'enquiry', p_id, previous, p_state);
    return jsonb_build_object('outcome', 'saved', 'entry', academy.enquiry_document(entry));
end;
$$;

grant create on schema public to tradecortex_enquiry_intake, tradecortex_enquiry_admin;
alter function public.submit_tc27_enquiry(text, text, text, text, text) owner to tradecortex_enquiry_intake;
alter function public.list_tc27_enquiries(text, integer, timestamptz, uuid) owner to tradecortex_enquiry_admin;
alter function public.read_tc27_enquiry(uuid) owner to tradecortex_enquiry_admin;
alter function public.update_tc27_enquiry(uuid, integer, text) owner to tradecortex_enquiry_admin;
revoke create on schema public from tradecortex_enquiry_intake, tradecortex_enquiry_admin;

revoke all on function public.submit_tc27_enquiry(text, text, text, text, text) from public, anon, authenticated, service_role;
grant execute on function public.submit_tc27_enquiry(text, text, text, text, text) to service_role;
revoke all on function public.list_tc27_enquiries(text, integer, timestamptz, uuid), public.read_tc27_enquiry(uuid),
    public.update_tc27_enquiry(uuid, integer, text) from public, anon, authenticated, service_role;
grant execute on function public.list_tc27_enquiries(text, integer, timestamptz, uuid), public.read_tc27_enquiry(uuid),
    public.update_tc27_enquiry(uuid, integer, text) to authenticated;
