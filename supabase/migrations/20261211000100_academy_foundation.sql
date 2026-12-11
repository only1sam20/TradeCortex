create schema academy;
create extension if not exists btree_gist with schema extensions;

create table academy.profiles (
    id uuid primary key default gen_random_uuid(),
    auth_user_id uuid unique references auth.users(id) on delete restrict,
    linked_profile_id uuid unique generated always as (
        case when auth_user_id is not null then id end
    ) stored,
    name text not null check (btrim(name) <> ''),
    email text not null unique check (email <> '' and email = lower(btrim(email))),
    created_at timestamptz not null default now()
);

create table academy.role_assignments (
    profile_id uuid not null references academy.profiles(id) on delete restrict,
    role text not null check (role = 'founder_admin'),
    granted_at timestamptz not null default now(),
    primary key (profile_id, role)
);

create table academy.cohorts (
    id uuid primary key default gen_random_uuid(),
    code text not null unique check (code <> '' and code = upper(btrim(code))),
    name text not null check (btrim(name) <> ''),
    time_zone text not null check (btrim(time_zone) <> '')
);

create table academy.cohort_phases (
    cohort_id uuid not null references academy.cohorts(id) on delete restrict,
    phase text not null check (phase in ('teaching', 'guidance')),
    starts_on date,
    ends_on date,
    primary key (cohort_id, phase),
    check (starts_on <= ends_on),
    exclude using gist (
        cohort_id extensions.gist_uuid_ops with =,
        daterange(starts_on, ends_on, '[]') with &&
    ) where (starts_on is not null and ends_on is not null)
);

create table academy.enrolments (
    id uuid primary key default gen_random_uuid(),
    profile_id uuid not null references academy.profiles(id) on delete restrict,
    cohort_id uuid not null references academy.cohorts(id) on delete restrict,
    state text not null default 'invited' check (state in ('invited', 'active', 'paused', 'ended')),
    active_profile_id uuid generated always as (
        case when state = 'active' then profile_id end
    ) stored references academy.profiles(linked_profile_id) on update restrict on delete restrict,
    replay_state text not null default 'pending'
        check (replay_state in ('pending', 'revoked', 'time_limited', 'open_ended')),
    replay_from timestamptz,
    replay_until timestamptz,
    created_at timestamptz not null default now(),
    state_changed_at timestamptz not null default now(),
    unique (profile_id, cohort_id),
    unique (id, cohort_id),
    check (
        (replay_state in ('pending', 'revoked') and replay_from is null and replay_until is null)
        or (replay_state = 'time_limited' and replay_from is not null and replay_until is not null
            and replay_from < replay_until)
        or (replay_state = 'open_ended' and replay_from is not null and replay_until is null)
    )
);

create table academy.enquiries (
    id uuid primary key default gen_random_uuid(),
    name text not null check (btrim(name) <> ''),
    email text not null check (email <> '' and email = lower(btrim(email))),
    message text not null check (btrim(message) <> ''),
    state text not null default 'new' check (state in ('new', 'reviewed', 'linked', 'closed')),
    received_at timestamptz not null default now(),
    handled_at timestamptz,
    handled_by uuid references academy.profiles(id) on delete restrict,
    enrolment_id uuid references academy.enrolments(id) on delete restrict,
    check (state <> 'linked' or enrolment_id is not null),
    check ((handled_at is null) = (handled_by is null))
);

create table academy.community_groups (
    code text primary key,
    name text not null check (btrim(name) <> ''),
    invite_url text,
    updated_at timestamptz not null default now()
);

create table academy.lifetime_entitlements (
    profile_id uuid not null references academy.profiles(id) on delete restrict,
    community_code text not null references academy.community_groups(code) on delete restrict,
    eligible_at timestamptz not null,
    granted_by uuid not null references academy.profiles(id) on delete restrict,
    invite_issued_at timestamptz,
    primary key (profile_id, community_code),
    check (invite_issued_at >= eligible_at)
);

create table academy.student_invitations (
    id uuid primary key default gen_random_uuid(),
    enrolment_id uuid not null references academy.enrolments(id) on delete restrict,
    recipient_email text not null
        check (recipient_email <> '' and recipient_email = lower(btrim(recipient_email))),
    generation integer not null check (generation > 0),
    token_digest bytea not null unique check (octet_length(token_digest) = 32),
    created_at timestamptz not null default now(),
    expires_at timestamptz not null check (expires_at > created_at),
    claim_id uuid,
    claim_until timestamptz,
    used_at timestamptz,
    superseded_at timestamptz,
    unique (enrolment_id, generation),
    check ((claim_id is null) = (claim_until is null)),
    check (used_at is null or (claim_id is null and superseded_at is null)),
    check (superseded_at is null or claim_id is null)
);

create unique index student_invitations_current on academy.student_invitations (enrolment_id)
    where used_at is null and superseded_at is null;

create table academy.delivery_outbox (
    id uuid primary key default gen_random_uuid(),
    invitation_id uuid not null unique references academy.student_invitations(id) on delete restrict,
    state text not null default 'queued'
        check (state in ('queued', 'leased', 'accepted', 'failed', 'uncertain', 'cancelled')),
    ciphertext bytea,
    key_ref text,
    created_at timestamptz not null default now(),
    first_attempt_at timestamptz,
    next_attempt_at timestamptz,
    lease_id uuid,
    lease_until timestamptz,
    attempts integer not null default 0 check (attempts >= 0),
    provider_message_id text,
    final_at timestamptz,
    last_error_code text,
    check ((ciphertext is null) = (key_ref is null)),
    check (key_ref is null or (btrim(key_ref) <> '' and octet_length(ciphertext) > 0)),
    check ((lease_id is null) = (lease_until is null)),
    check ((state = 'leased') = (lease_id is not null)),
    check (state not in ('queued', 'leased') or ciphertext is not null),
    check (state not in ('accepted', 'cancelled') or (ciphertext is null and final_at is not null))
);

create table academy.telegram_class_groups (
    id uuid primary key default gen_random_uuid(),
    cohort_id uuid not null references academy.cohorts(id) on delete restrict,
    private_chat_ref text not null unique check (private_chat_ref ~ '^[1-9][0-9]*$'),
    join_request_url text,
    created_at timestamptz not null default now(),
    retired_at timestamptz,
    unique (id, cohort_id),
    check (retired_at >= created_at)
);

create unique index telegram_class_groups_current on academy.telegram_class_groups (cohort_id)
    where retired_at is null;

create table academy.lessons (
    id uuid primary key default gen_random_uuid(),
    cohort_id uuid not null references academy.cohorts(id) on delete restrict,
    position integer not null check (position > 0),
    title text not null check (btrim(title) <> ''),
    topic text not null check (btrim(topic) <> ''),
    starts_at timestamptz,
    notes text not null default '',
    materials jsonb not null default '[]'::jsonb check (jsonb_typeof(materials) = 'array'),
    state text not null default 'draft' check (state in ('draft', 'published', 'withdrawn')),
    published_at timestamptz,
    show_in_public_schedule boolean not null default false,
    live_group_id uuid,
    live_url text,
    unique (id, cohort_id),
    unique (cohort_id, position),
    foreign key (live_group_id, cohort_id) references academy.telegram_class_groups(id, cohort_id)
        on delete restrict,
    check ((live_group_id is null) = (live_url is null)),
    check (state <> 'published' or published_at is not null)
);

create table academy.lesson_replays (
    lesson_id uuid primary key,
    cohort_id uuid not null,
    class_group_id uuid not null,
    message_id bigint not null check (message_id > 0),
    topic_thread_id bigint check (topic_thread_id > 0),
    post_url text not null,
    published_at timestamptz not null default now(),
    foreign key (lesson_id, cohort_id) references academy.lessons(id, cohort_id) on delete restrict,
    foreign key (class_group_id, cohort_id) references academy.telegram_class_groups(id, cohort_id)
        on delete restrict
);

create table academy.telegram_memberships (
    enrolment_id uuid not null,
    class_group_id uuid not null,
    cohort_id uuid not null,
    state text not null check (state in ('awaiting_approval', 'approved', 'removal_due', 'removed')),
    changed_at timestamptz not null default now(),
    changed_by uuid references academy.profiles(id) on delete restrict,
    primary key (enrolment_id, class_group_id),
    foreign key (enrolment_id, cohort_id) references academy.enrolments(id, cohort_id) on delete restrict,
    foreign key (class_group_id, cohort_id) references academy.telegram_class_groups(id, cohort_id)
        on delete restrict
);

create table academy.content_entries (
    id uuid primary key default gen_random_uuid(),
    kind text not null check (kind in ('home', 'founder', 'guide', 'mentorship', 'cohort')),
    slug text not null check (btrim(slug) <> ''),
    cohort_id uuid unique references academy.cohorts(id) on delete restrict,
    draft_revision_id uuid,
    published_revision_id uuid,
    published_at timestamptz,
    published_by uuid references academy.profiles(id) on delete restrict,
    unique (kind, slug),
    check ((kind = 'cohort') = (cohort_id is not null)),
    check (kind not in ('home', 'founder') or slug = kind),
    check ((published_revision_id is null) = (published_at is null)),
    check ((published_revision_id is null) = (published_by is null))
);

create table academy.content_revisions (
    id uuid primary key default gen_random_uuid(),
    entry_id uuid not null references academy.content_entries(id) on delete restrict,
    revision_no integer not null check (revision_no > 0),
    title text not null check (btrim(title) <> ''),
    body text not null,
    attributes jsonb not null default '{}'::jsonb check (jsonb_typeof(attributes) = 'object'),
    created_at timestamptz not null default now(),
    created_by uuid not null references academy.profiles(id) on delete restrict,
    unique (entry_id, id),
    unique (entry_id, revision_no)
);

alter table academy.content_entries
    add foreign key (id, draft_revision_id) references academy.content_revisions(entry_id, id)
        on delete restrict,
    add foreign key (id, published_revision_id) references academy.content_revisions(entry_id, id)
        on delete restrict;

create table academy.reviews (
    id uuid primary key default gen_random_uuid(),
    relationship_kind text not null check (relationship_kind in ('prior_mentorship', 'personal_guidance')),
    mentorship_entry_id uuid references academy.content_entries(id) on delete restrict,
    enrolment_id uuid references academy.enrolments(id) on delete restrict,
    verified_by uuid not null references academy.profiles(id) on delete restrict,
    verified_at timestamptz not null default now(),
    state text not null default 'invited'
        check (state in ('invited', 'pending', 'returned', 'published', 'withdrawn')),
    latest_revision_id uuid,
    published_revision_id uuid,
    published_at timestamptz,
    updated_at timestamptz not null default now(),
    check ((state = 'published') = (published_revision_id is not null)),
    check ((published_revision_id is null) = (published_at is null)),
    check (
        published_revision_id is null
        or (latest_revision_id is not null and published_revision_id = latest_revision_id)
    )
);

create table academy.review_invitations (
    id uuid primary key default gen_random_uuid(),
    review_id uuid not null references academy.reviews(id) on delete restrict,
    generation integer not null check (generation > 0),
    token_digest bytea not null unique check (octet_length(token_digest) = 32),
    issued_at timestamptz not null default now(),
    expires_at timestamptz not null check (expires_at > issued_at),
    used_at timestamptz,
    superseded_at timestamptz,
    unique (review_id, generation),
    check (used_at is null or superseded_at is null)
);

create unique index review_invitations_current on academy.review_invitations (review_id)
    where used_at is null and superseded_at is null;

create table academy.review_revisions (
    id uuid primary key default gen_random_uuid(),
    review_id uuid not null references academy.reviews(id) on delete restrict,
    revision_no integer not null check (revision_no > 0),
    public_name text,
    body text,
    created_at timestamptz not null default now(),
    submitted_at timestamptz,
    consent_version text,
    consented_at timestamptz,
    consent_revoked_at timestamptz,
    unique (review_id, id),
    unique (review_id, revision_no),
    check (submitted_at is null or (nullif(btrim(public_name), '') is not null and nullif(btrim(body), '') is not null)),
    check ((consent_version is null) = (consented_at is null)),
    check (consented_at is null or (submitted_at is not null and btrim(consent_version) <> '')),
    check (consent_revoked_at is null or (consented_at is not null and consent_revoked_at >= consented_at))
);

create unique index review_revisions_open_draft on academy.review_revisions (review_id)
    where submitted_at is null;

alter table academy.reviews
    add foreign key (id, latest_revision_id) references academy.review_revisions(review_id, id)
        on delete restrict,
    add foreign key (id, published_revision_id) references academy.review_revisions(review_id, id)
        on delete restrict;

create table academy.evidence_objects (
    id uuid primary key default gen_random_uuid(),
    revision_id uuid not null references academy.review_revisions(id) on delete restrict,
    original_key text unique,
    display_key text unique,
    state text not null default 'reserved' check (state in ('reserved', 'ready', 'rejected', 'purge_due', 'purged')),
    size_bytes bigint check (size_bytes > 0),
    media_type text,
    created_at timestamptz not null default now(),
    reservation_expires_at timestamptz not null check (reservation_expires_at > created_at),
    upload_grant_expires_at timestamptz,
    approved_at timestamptz,
    purge_after timestamptz,
    check (original_key <> display_key),
    check (state <> 'reserved' or original_key is not null),
    check (state <> 'ready' or (original_key is not null and display_key is not null
        and size_bytes is not null and nullif(btrim(media_type), '') is not null)),
    check (state <> 'purged' or (original_key is null and display_key is null))
);

create table academy.admin_activity (
    id uuid primary key default gen_random_uuid(),
    actor_profile_id uuid references academy.profiles(id) on delete set null,
    actor_kind text not null check (actor_kind in ('founder', 'system')),
    action text not null check (btrim(action) <> ''),
    target_kind text not null check (btrim(target_kind) <> ''),
    target_id uuid not null,
    related_id uuid,
    previous_state text,
    new_state text,
    occurred_at timestamptz not null default now()
);

create table academy.abuse_counters (
    purpose text not null check (btrim(purpose) <> ''),
    subject_digest bytea not null check (octet_length(subject_digest) = 32),
    window_started_at timestamptz not null,
    expires_at timestamptz not null check (expires_at > window_started_at),
    request_count integer not null check (request_count > 0),
    primary key (purpose, subject_digest, window_started_at)
);

create index enrolments_roster on academy.enrolments (cohort_id, state, profile_id);
create index enquiries_queue on academy.enquiries (state, received_at);
create index outbox_queue on academy.delivery_outbox (state, next_attempt_at);
create index lessons_schedule on academy.lessons (cohort_id, starts_at, position);
create index memberships_queue on academy.telegram_memberships (class_group_id, state);
create index reviews_queue on academy.reviews (state, updated_at);
create index evidence_revision on academy.evidence_objects (revision_id, state);
create index evidence_purge on academy.evidence_objects (state, purge_after);
create index evidence_reserved_expiry on academy.evidence_objects (reservation_expires_at) where state = 'reserved';
create index activity_target on academy.admin_activity (target_kind, target_id, occurred_at);
create index abuse_counter_expiry on academy.abuse_counters (expires_at);

revoke all on schema academy from public, anon, authenticated, service_role;
revoke all on all tables in schema academy from public, anon, authenticated, service_role;
alter default privileges in schema academy revoke all on tables from public, anon, authenticated, service_role;

do $$
declare
    table_name text;
begin
    for table_name in
        select tablename from pg_catalog.pg_tables where schemaname = 'academy'
    loop
        execute format('alter table academy.%I enable row level security', table_name);
        execute format('alter table academy.%I force row level security', table_name);
    end loop;
end;
$$;
