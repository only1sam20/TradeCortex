"use client";

import { useRef, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { guideVideoUrl } from "@/lib/guide-links";
import type { AdminContent, ContentCreate, ContentDraft, ContentKind, ContentPublication } from "@/lib/server/admin-content";
import { useHydrated } from "@/lib/use-hydrated";
import styles from "../enquiries/inbox.module.css";
import formStyles from "../lessons/lesson-editor.module.css";
import { contentKinds, contentLabels } from "./content-kinds";

const endpoint = "/api/v1/admin/content";
const optionalFields = {
  home: { key: "youtubeVideoId", label: "YouTube video ID", maxLength: 11, pattern: "[A-Za-z0-9_\\-]{11}" },
  founder: { key: "photoAssetRef", label: "Photo asset reference", maxLength: 400 },
  guide: { key: "youtubeUrl", label: "YouTube video URL", maxLength: 2048 },
  mentorship: null,
  cohort: { key: "enquiryPath", label: "Enquiry page path", maxLength: 512 },
} as const;
const phases = ["teaching", "guidance"] as const;
const phaseLabels = { teaching: "Teaching", guidance: "Guidance" };

type DraftFields = { title: string; body: string; extra: string };
type Feedback = { message: string; error?: boolean; reload?: boolean };
type Revision = NonNullable<AdminContent["draft"]>;
type Phase = typeof phases[number];
type Action = "create" | "draft" | "publication";

const errors: Record<string, string> = {
  STALE_RECORD: "This entry changed. Reload it before submitting again.",
  PRECONDITION_REQUIRED: "Reload this entry before submitting again.",
  SIGN_IN_REQUIRED: "Sign in and verify founder access before trying again.",
  ACCESS_DENIED: "Verify founder access on the Admin Dashboard before trying again.",
  RATE_LIMITED: "Too many requests. Try again shortly.",
  RESOURCE_UNAVAILABLE: "This content entry is unavailable.",
};

function failure(action: Action, code?: string): Feedback {
  const reload = code === "STALE_RECORD" || code === "PRECONDITION_REQUIRED";
  const conflict = action === "create"
    ? "An entry already uses this kind and slug or cohort."
    : "Check the saved draft and any confirmed phase dates before publishing again.";
  const validation = action === "publication"
    ? "Check the published content requirements and the confirmed phase dates."
    : "Check the content fields and try again.";
  const message = code === "STATE_CONFLICT" ? conflict
    : code === "VALIDATION_FAILED" ? validation
      : errors[code ?? ""] ?? "This change could not be saved. Try again shortly.";
  return { message, error: true, reload };
}

function savedFields(kind: ContentKind, revision?: Revision | null): DraftFields {
  const field = optionalFields[kind];
  const draft = revision?.content;
  return { title: draft?.title ?? "", body: draft?.body ?? "", extra: field ? draft?.[field.key] ?? "" : "" };
}

function ContentFeedback({ feedback }: { feedback: Feedback | null }) {
  if (!feedback) return null;
  return (
    <div className={formStyles.fields}>
      <p role={feedback.error ? "alert" : "status"} className={feedback.error ? styles.error : undefined}>{feedback.message}</p>
      {feedback.reload && <button type="button" className="button button-outline" onClick={() => window.location.reload()}>
        Reload content
      </button>}
    </div>
  );
}

function RevisionPreview({ kind, revision }: { kind: ContentKind; revision: Revision }) {
  const field = optionalFields[kind];
  const extra = field && revision.content[field.key];
  return (
    <article className={formStyles.fields}>
      <h3>{revision.content.title}</h3>
      <p className={styles.message}>{revision.content.body || "No body text."}</p>
      {field && extra && (
        <dl className={styles.meta}>
          <div><dt>{field.label}</dt><dd>{extra}</dd></div>
        </dl>
      )}
    </article>
  );
}

export function ContentEditor({ initialKind, initialEntry, initialEtag }: {
  initialKind?: ContentKind;
  initialEntry?: AdminContent;
  initialEtag?: string;
}) {
  const router = useRouter();
  const ready = useHydrated();
  const [entry, setEntry] = useState(initialEntry);
  const [kind, setKind] = useState<ContentKind>(initialEntry?.kind ?? initialKind ?? "guide");
  const [slug, setSlug] = useState("");
  const [etag, setEtag] = useState(initialEtag);
  const [fields, setFields] = useState(() => savedFields(kind, initialEntry?.draft ?? initialEntry?.published));
  const [enabledPhases, setEnabledPhases] = useState<Phase[]>([]);
  const [dateFormVersion, setDateFormVersion] = useState(0);
  const [saveFeedback, setSaveFeedback] = useState<Feedback | null>(null);
  const [publishFeedback, setPublishFeedback] = useState<Feedback | null>(null);
  const [busy, setBusy] = useState(false);
  const submitting = useRef(false);
  const field = optionalFields[kind];
  const fixedSlug = kind === "home" || kind === "founder";
  const previous = savedFields(kind, entry?.draft ?? entry?.published);
  const dirty = fields.title !== previous.title || fields.body !== previous.body || fields.extra !== previous.extra;
  const disabled = !ready || busy;
  const reloadRequired = saveFeedback?.reload || publishFeedback?.reload;
  const draft = entry?.draft;
  const alreadyPublished = Boolean(draft && draft.id === entry?.published?.id);
  const canPublish = Boolean(draft?.content.body.trim() && (kind !== "founder" || Array.from(draft.content.title).length <= 120));

  async function change(action: Action, payload: ContentCreate | ContentDraft | ContentPublication) {
    if (submitting.current || disabled || reloadRequired) return;
    const feedback = action === "publication" ? setPublishFeedback : setSaveFeedback;
    const url = action === "create" ? endpoint : `${endpoint}/${entry?.id}/${action}`;
    submitting.current = true;
    setBusy(true);
    feedback(null);
    try {
      const response = await fetch(url, {
        method: action === "create" ? "POST" : "PUT",
        headers: { "Content-Type": "application/json", ...(etag ? { "If-Match": etag } : {}) },
        body: JSON.stringify(payload),
      });
      if (!response.ok) {
        const issue = await response.json().catch(() => ({})) as { code?: string };
        feedback(failure(action, issue.code));
        return;
      }
      const updated = await response.json() as AdminContent;
      const nextEtag = response.headers.get("ETag");
      if (!nextEtag || typeof updated.id !== "string") {
        feedback({ message: "Reload the content workspace to confirm the change.", error: true, reload: true });
        return;
      }
      setEntry(updated);
      setEtag(nextEtag);
      setFields(savedFields(updated.kind, updated.draft ?? updated.published));
      if (action === "create") {
        router.replace(`/admin/content/${encodeURIComponent(updated.id)}`);
      } else if (action === "draft") {
        feedback({ message: "Draft saved." });
        setPublishFeedback(null);
      } else {
        feedback({ message: "Content published." });
        setEnabledPhases([]);
        setDateFormVersion((value) => value + 1);
      }
    } catch {
      feedback(failure(action));
    } finally {
      submitting.current = false;
      setBusy(false);
    }
  }

  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (entry && !dirty) return;
    const content: ContentDraft = { title: fields.title.trim(), body: fields.body };
    const extra = fields.extra.trim();
    if (kind === "guide" && extra && !guideVideoUrl.safeParse(extra).success) {
      setSaveFeedback({ message: "Enter a YouTube watch, Shorts or youtu.be link without extra parameters.", error: true });
      return;
    }
    if (field && extra) content[field.key] = extra;
    if (entry) {
      void change("draft", content);
      return;
    }
    const cohortCode = new FormData(event.currentTarget).get("cohortCode");
    void change("create", {
      kind, slug: fixedSlug ? kind : slug, draft: content,
      ...(kind === "cohort" && typeof cohortCode === "string" ? { cohortCode } : {}),
    });
  }

  function publish(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!draft || !canPublish || dirty || (alreadyPublished && !enabledPhases.length)) return;
    const form = new FormData(event.currentTarget);
    const phaseDates = enabledPhases.map((phase) => ({
      phase,
      startsOn: String(form.get(`${phase}-start`) ?? "") || null,
      endsOn: String(form.get(`${phase}-end`) ?? "") || null,
    }));
    if (phaseDates.some(({ startsOn, endsOn }) => startsOn && endsOn && startsOn > endsOn)) {
      setPublishFeedback({ message: "A phase must end on or after its start date.", error: true });
      return;
    }
    void change("publication", { revisionId: draft.id, ...(phaseDates.length ? { phaseDates } : {}) });
  }

  return (
    <>
      <section className={styles.panel} aria-labelledby="draft-heading">
        <h2 id="draft-heading">{entry ? "Edit draft" : "New draft"}</h2>
        {entry && (
          <dl className={styles.meta}>
            <div><dt>Slug</dt><dd>{entry.slug}</dd></div>
            {entry.cohortCode && <div><dt>Cohort</dt><dd>{entry.cohortCode}</dd></div>}
          </dl>
        )}
        <form className={formStyles.form} onSubmit={save} aria-busy={busy}>
          <fieldset className={formStyles.fields} disabled={disabled}>
            {!entry && (
              <>
                <div className={formStyles.pair}>
                  <label>Content kind
                    <select value={kind} onChange={(event) => {
                      setKind(event.target.value as ContentKind);
                      setFields({ ...fields, extra: "" });
                    }}>
                      {contentKinds.map((option) => <option key={option} value={option}>{contentLabels[option]}</option>)}
                    </select>
                  </label>
                  <label>Slug
                    <input value={fixedSlug ? kind : slug} readOnly={fixedSlug} maxLength={100}
                      pattern="[a-z0-9]+(?:-[a-z0-9]+)*" required
                      onChange={(event) => setSlug(event.target.value)} aria-describedby="slug-hint" />
                    <small id="slug-hint">Use lowercase letters, numbers and hyphens.</small>
                  </label>
                </div>
                {kind === "cohort" && <label>Cohort code
                  <input name="cohortCode" maxLength={24} pattern="[A-Z0-9][A-Z0-9\-]{1,23}" required />
                </label>}
              </>
            )}
            <label>Title
              <input value={fields.title} onChange={(event) => setFields({ ...fields, title: event.target.value })}
                maxLength={160} required />
            </label>
            <label>Body
              <textarea value={fields.body} onChange={(event) => setFields({ ...fields, body: event.target.value })}
                maxLength={20000} rows={9} />
            </label>
            {field && (
              <label>{field.label} (optional)
                <input type={kind === "guide" ? "url" : "text"} value={fields.extra} maxLength={field.maxLength}
                  pattern={"pattern" in field ? field.pattern : undefined}
                  onChange={(event) => setFields({ ...fields, extra: event.target.value })} />
              </label>
            )}
            <button className="button button-primary" disabled={reloadRequired || Boolean(entry && !dirty)} type="submit">
              {entry ? "Save draft" : "Create draft"}
            </button>
          </fieldset>
          <ContentFeedback feedback={saveFeedback} />
        </form>
      </section>
      {entry && (
        <section className={styles.panel} aria-labelledby="publication-heading">
          <h2 id="publication-heading">Publication</h2>
          {kind !== "guide" && <p>Publication records the approved revision. Public pages for this content kind are planned for a later milestone.</p>}
          {draft && <details className={formStyles.fields}>
            <summary>Preview saved draft</summary>
            <RevisionPreview kind={kind} revision={draft} />
          </details>}
          {entry.published ? <details className={formStyles.fields}>
            <summary>View current publication</summary>
            <RevisionPreview kind={kind} revision={entry.published} />
          </details> : <p>No revision has been published.</p>}
          {dirty && <p>Save your changes before publishing.</p>}
          {draft && !canPublish && (
            <p>Publication requires body text{kind === "founder" ? " and a title of 120 characters or fewer" : ""}.</p>
          )}
          <form className={formStyles.form} onSubmit={publish} aria-busy={busy}>
            <fieldset className={formStyles.fields} disabled={disabled}>
              {kind === "cohort" && draft && (
                <fieldset className={formStyles.fields} key={dateFormVersion}>
                  <legend>Confirmed phase dates</legend>
                  <p>Choose the phases to update. Leave a date blank to clear it.</p>
                  {phases.map((phase) => {
                    const enabled = enabledPhases.includes(phase);
                    return (
                      <div key={phase} className={formStyles.fields}>
                        <label className={formStyles.checkbox}>
                          <input type="checkbox" checked={enabled} onChange={(event) => {
                            const checked = event.target.checked;
                            setEnabledPhases((current) => checked ? [...current, phase] : current.filter((value) => value !== phase));
                          }} /> Update {phase} dates
                        </label>
                        {enabled && <div className={formStyles.pair}>
                          <label>{phaseLabels[phase]} starts<input name={`${phase}-start`} type="date" /></label>
                          <label>{phaseLabels[phase]} ends<input name={`${phase}-end`} type="date" /></label>
                        </div>}
                      </div>
                    );
                  })}
                </fieldset>
              )}
              {alreadyPublished && kind !== "cohort" && !dirty ? <p>The saved draft is published.</p> : (
                <button className="button button-primary" type="submit"
                  disabled={reloadRequired || dirty || !canPublish || (alreadyPublished && !enabledPhases.length)}>
                  {alreadyPublished ? "Publish phase dates" : "Publish saved draft"}
                </button>
              )}
            </fieldset>
            <ContentFeedback feedback={publishFeedback} />
          </form>
        </section>
      )}
    </>
  );
}
